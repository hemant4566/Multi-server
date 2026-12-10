#!/bin/bash
set -euo pipefail
cat > /tmp/remove.py <<'WLST'
import os
e = os.environ
f = open('/run/secrets/wls_admin'); cred = dict([l.strip().split('=', 1) for l in f.read().splitlines() if '=' in l]); f.close()
connect(cred['username'], cred['password'], 't3s://%s:%s' % (e['ADMIN_HOST'], e['ADMIN_PORT']))
n = e['SERVER_NAME']
try:
    shutdown(n, 'Server', force='true', block='true')
except Exception, ex:
    print('Shutdown request returned: ' + str(ex))
edit(); startEdit(120000, 300000, 'true'); cd('/')
s = getMBean('/Servers/' + n)
if s is not None:
    s.setCluster(None); s.setMachine(None); cmo.destroyServer(s)
m = getMBean('/Machines/machine-' + n)
if m is not None:
    cmo.destroyMachine(m)
save(); activate(block='true'); disconnect(); exit()
WLST
WLST_PROPERTIES="$TRUST_OPTS" wlst.sh -skipWLSModuleScanning /tmp/remove.py
