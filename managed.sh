#!/bin/bash
set -euo pipefail
set -a; . /run/secrets/app_env; set +a
install -m 600 /run/secrets/wls_admin /run/wls/boot.properties
export JAVA_OPTIONS="${JAVA_OPTIONS:-} $TRUST_OPTS -Dweblogic.system.BootIdentityFile=/run/wls/boot.properties"
D=/u01/oracle/user_projects/domains/$DOMAIN_NAME
if [ ! -f "$D/bin/startManagedWebLogic.sh" ]; then
  /u01/oracle/oracle_common/common/bin/unpack.sh -template=/export/managed-domain.jar -domain="$D" -log=STDOUT -log_priority=WARNING
  [ -f "$D/bin/startManagedWebLogic.sh" ] || exit 1
fi
U=$(sed -n 's/^username=//p' /run/secrets/wls_admin | tr -d '\r'); P=$(sed -n 's/^password=//p' /run/secrets/wls_admin | tr -d '\r')
printf 'user = "%s:%s"\n' "$U" "$P" > /run/wls/curl.cfg; unset U P; chmod 600 /run/wls/curl.cfg
A=https://$ADMIN_HOST:$ADMIN_PORT
until curl -ksf -o /dev/null "$A/weblogic/ready"; do echo "Waiting for $A"; sleep 10; done
c=$(curl -ks -K /run/wls/curl.cfg -o /dev/null -w '%{http_code}' -H 'Accept: application/json' "$A/management/weblogic/latest/domainConfig/servers/$SERVER_NAME")
if [ "$c" = 404 ]; then
cat > /tmp/register.py <<'WLST'
import os
e = os.environ
def sec(n):
    f = open('/run/secrets/' + n); v = f.read().strip(); f.close(); return v
cred = dict([l.strip().split('=', 1) for l in sec('wls_admin').splitlines() if '=' in l])
ks = sec('keystore_password')
connect(cred['username'], cred['password'], 't3s://%s:%s' % (e['ADMIN_HOST'], e['ADMIN_PORT']))
n = e['SERVER_NAME']; h = e['SERVER_HOST']
edit(); startEdit(120000, 300000, 'true'); cd('/')
if getMBean('/Servers/' + n) is None:
    s = cmo.createServer(n)
    s.setListenAddress(h); s.setListenPortEnabled(false); s.setAdministrationPort(int(e['MS_ADMIN_PORT']))
    s.setKeyStores('CustomIdentityAndCustomTrust')
    s.setCustomIdentityKeyStoreFileName('/run/secrets/identity.p12'); s.setCustomIdentityKeyStoreType('PKCS12')
    s.setCustomIdentityKeyStorePassPhrase(ks)
    s.setCustomTrustKeyStoreFileName('/run/secrets/trust.p12'); s.setCustomTrustKeyStoreType('PKCS12')
    ssl = s.getSSL(); ssl.setEnabled(true); ssl.setListenPort(int(e['MS_PORT']))
    ssl.setServerPrivateKeyAlias('wls-identity'); ssl.setServerPrivateKeyPassPhrase(ks)
    m = cmo.createUnixMachine('machine-' + n); nm = m.getNodeManager()
    nm.setNMType('SSL'); nm.setListenAddress(h); nm.setListenPort(int(e['NM_PORT']))
    s.setMachine(m); s.setCluster(getMBean('/Clusters/' + e['CLUSTER_NAME']))
save(); activate(block='true'); disconnect(); exit()
WLST
WLST_PROPERTIES="$TRUST_OPTS" wlst.sh -skipWLSModuleScanning /tmp/register.py
rm -f /tmp/register.py
elif [ "$c" != 200 ]; then echo "Registration check failed: HTTP $c"; exit 1; fi
NM=/run/wls/nm; mkdir -p "$NM"; KS=$(tr -d '\r\n' < /run/secrets/keystore_password)
echo "$DOMAIN_NAME=$D" > "$NM/nodemanager.domains"
cat > "$NM/nodemanager.properties" <<NMPROPS
ListenAddress=$SERVER_HOST
ListenPort=$NM_PORT
SecureListener=true
AuthenticationEnabled=true
NodeManagerHome=$NM
DomainsFile=$NM/nodemanager.domains
DomainsFileEnabled=true
LogFile=$NM/nodemanager.log
LogToStderr=true
LogLevel=INFO
JavaHome=$JAVA_HOME
CrashRecoveryEnabled=false
NativeVersionEnabled=true
QuitEnabled=false
StateCheckInterval=500
weblogic.StartScriptEnabled=true
weblogic.StartScriptName=startWebLogic.sh
weblogic.StopScriptEnabled=false
KeyStores=CustomIdentityAndCustomTrust
CustomIdentityKeyStoreFileName=/run/secrets/identity.p12
CustomIdentityKeyStoreType=PKCS12
CustomIdentityKeyStorePassPhrase=$KS
CustomIdentityAlias=wls-identity
CustomIdentityPrivateKeyPassPhrase=$KS
CustomTrustKeyStoreFileName=/run/secrets/trust.p12
CustomTrustKeyStoreType=PKCS12
NMPROPS
unset KS; chmod 600 "$NM/nodemanager.properties"
L=$D/servers/$SERVER_NAME/logs; mkdir -p "$L"; touch "$L/$SERVER_NAME.out"
tail -n0 -F "$L/$SERVER_NAME.out" 2>/dev/null &
( until (exec 3<>/dev/tcp/$SERVER_HOST/$NM_PORT) 2>/dev/null; do sleep 2; done
  for i in $(seq 1 30); do
    c=$(curl -ks -K /run/wls/curl.cfg -X POST -H 'X-Requested-By: podman' -H 'Content-Type: application/json' -H 'Accept: application/json' -d '{}' -o /dev/null -w '%{http_code}' "$A/management/weblogic/latest/domainRuntime/serverLifeCycleRuntimes/$SERVER_NAME/start")
    echo "start request for $SERVER_NAME: HTTP $c"; [ "$c" = 200 ] && break; sleep 10
  done ) &
wls_pids() { for p in /proc/[0-9]*; do [ "$(readlink "$p/exe" 2>/dev/null)" = "$JAVA_HOME/bin/java" ] && tr '\0' ' ' < "$p/cmdline" | grep -q ' weblogic.Server' && echo "${p#/proc/}"; done; true; }
on_stop() { kill -TERM $(wls_pids) 2>/dev/null || true; for i in $(seq 1 90); do [ -z "$(wls_pids)" ] && break; sleep 1; done; kill -TERM "$NMPID" 2>/dev/null || true; }
trap on_stop TERM INT
export NODEMGR_HOME=$NM
JAVA_OPTIONS="$JAVA_OPTIONS -Dweblogic.RootDirectory=$D" /u01/oracle/wlserver/server/bin/startNodeManager.sh &
NMPID=$!
set +e; wait "$NMPID"; rc=$?; wait "$NMPID" 2>/dev/null; exit "$rc"
