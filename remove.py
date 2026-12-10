# Run from the Admin Server container, using its protected credentials and CA trust.
import os
from java.lang import System
E = os.environ
S = '/run/secrets/'
def sec(name):
    f = open(S + name)
    try: return f.read().strip()
    finally: f.close()
cred = dict([line.strip().split('=', 1) for line in sec('wls_admin').splitlines() if '=' in line])
System.setProperty('weblogic.security.TrustKeyStore', 'CustomTrust')
System.setProperty('weblogic.security.CustomTrustKeyStoreFileName', S + 'trust.p12')
System.setProperty('weblogic.security.CustomTrustKeyStoreType', 'PKCS12')
System.setProperty('weblogic.security.CustomTrustKeyStorePassPhrase', sec('keystore_password'))
connect(cred['username'], cred['password'], 't3s://%s:%s' % (E['ADMIN_HOST'], E['ADMIN_PORT']))
n = E['REMOVE_SERVER']
domainRuntime()
lifecycle = getMBean('/ServerLifeCycleRuntimes/' + n)
if lifecycle is not None and lifecycle.getState() != 'SHUTDOWN':
    disconnect(); raise Exception('Stop managed server and its container before removing it')
edit(); startEdit(120000, 300000, 'true'); cd('/')
s = getMBean('/Servers/' + n)
if s is not None:
    s.setCluster(None); s.setMachine(None); cmo.destroyServer(s)
m = getMBean('/Machines/machine-' + n)
if m is not None: cmo.destroyMachine(m)
save(); activate(block='true'); disconnect(); exit()
