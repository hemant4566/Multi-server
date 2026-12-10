#!/bin/bash
source /opt/wls-platform/common.sh
prepare_boot
prepare_curl
if [[ ! -f "$D/bin/startManagedWebLogic.sh" ]]; then
  [[ -s /export/managed-domain.jar ]] || { echo 'Missing managed-domain.jar; start admin first or import template'; exit 1; }
  /u01/oracle/oracle_common/common/bin/unpack.sh -template=/export/managed-domain.jar -domain="$D" -log=STDOUT -log_priority=WARNING
  [[ -f "$D/bin/startManagedWebLogic.sh" ]] || { echo 'Unpack failed'; exit 1; }
fi
A="https://${ADMIN_HOST}:${ADMIN_PORT}"
ready=0
for ((i=0;i<90;i++)); do
  if https --fail -o /dev/null "$A/weblogic/ready"; then ready=1; break; fi
  echo "Waiting for verified TLS connection to $A"; sleep 10
done
[[ "$ready" == 1 ]] || { echo 'Admin readiness failed; check DNS, trust and firewall'; exit 1; }
c=$(https -K /run/wls/curl.cfg -o /dev/null -w '%{http_code}' -H 'Accept: application/json' "$A/management/weblogic/latest/domainConfig/servers/$SERVER_NAME")
[[ "$c" == 200 || "$c" == 404 ]] || { echo "Admin registration check failed (HTTP $c)"; exit 1; }
# The online WLST script is idempotent and also detects changed listen ports.
wlst.sh -skipWLSModuleScanning "$PLATFORM/register.py"
NM=/run/wls/nm; mkdir -p "$NM"
KS=$(tr -d '\r\n' < "$SECRETS/keystore_password")
printf '%s=%s\n' "$DOMAIN_NAME" "$D" > "$NM/nodemanager.domains"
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
CustomIdentityKeyStoreFileName=$SECRETS/identity.p12
CustomIdentityKeyStoreType=PKCS12
CustomIdentityKeyStorePassPhrase=$KS
CustomIdentityAlias=wls-identity
CustomIdentityPrivateKeyPassPhrase=$KS
CustomTrustKeyStoreFileName=$SECRETS/trust.p12
CustomTrustKeyStoreType=PKCS12
CustomTrustKeyStorePassPhrase=$KS
NMPROPS
unset KS
chmod 600 "$NM/nodemanager.properties" "$NM/nodemanager.domains"
L="$D/servers/$SERVER_NAME/logs"; mkdir -p "$L"; touch "$L/$SERVER_NAME.out"
tail -n0 -F "$L/$SERVER_NAME.out" 2>/dev/null & TAILPID=$!
export NODEMGR_HOME="$NM"
JAVA_OPTIONS="$JAVA_OPTIONS -Dweblogic.RootDirectory=$D" /u01/oracle/wlserver/server/bin/startNodeManager.sh & NMPID=$!
request_start() {
  local i c
  for ((i=0;i<90;i++)); do
    kill -0 "$NMPID" 2>/dev/null || return 1
    if (exec 3<>/dev/tcp/"$SERVER_HOST"/"$NM_PORT") 2>/dev/null; then break; fi
    sleep 2
  done
  for ((i=0;i<30;i++)); do
    c=$(https -K /run/wls/curl.cfg -X POST -H 'X-Requested-By: podman' -H 'Content-Type: application/json' \
      -H 'Accept: application/json' -d '{}' -o /dev/null -w '%{http_code}' \
      "$A/management/weblogic/latest/domainRuntime/serverLifeCycleRuntimes/$SERVER_NAME/start") || c=000
    echo "Start request for $SERVER_NAME: HTTP $c"
    [[ "$c" == 200 || "$c" == 202 ]] && return 0
    if https --fail -o /dev/null "https://$SERVER_HOST:$MS_ADMIN_PORT/weblogic/ready"; then return 0; fi
    sleep 10
  done
  echo 'Node Manager start request failed'; return 1
}
(request_start || kill -TERM "$NMPID" 2>/dev/null || true) & REQPID=$!
wls_pids() {
  local p
  for p in /proc/[0-9]*; do
    [[ "$(readlink "$p/exe" 2>/dev/null || true)" == "$JAVA_HOME/bin/java" ]] || continue
    if tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q ' weblogic.Server'; then echo "${p#/proc/}"; fi
  done
  return 0
}
on_stop() {
  trap - TERM INT
  kill "$REQPID" 2>/dev/null || true
  local pids i; pids=$(wls_pids)
  if [[ -n "$pids" ]]; then
    # shellcheck disable=SC2086
    kill -TERM $pids 2>/dev/null || true
    for ((i=0;i<90;i++)); do [[ -z "$(wls_pids)" ]] && break; sleep 1; done
  fi
  kill -TERM "$NMPID" "$TAILPID" 2>/dev/null || true
  wait "$NMPID" 2>/dev/null || true
  exit 0
}
trap on_stop TERM INT
set +e; wait "$NMPID"; rc=$?; kill "$TAILPID" "$REQPID" 2>/dev/null; exit "$rc"
