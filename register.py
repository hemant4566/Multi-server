# Oracle WLST / Jython. Passwords are read from protected files, not CLI arguments.
import os
from java.lang import System
E = os.environ
S = '/run/secrets/'
def sec(name):
    f = open(S + name)
    try: return f.read().strip()
    finally: f.close()
cred = dict([line.strip().split('=',1) for line in sec('wls_admin').splitlines() if '=' in line])
ks = sec('keystore_password')
System.setProperty('weblogic.security.TrustKeyStore', 'CustomTrust')
System.setProperty('weblogic.security.CustomTrustKeyStoreFileName', S + 'trust.p12')
System.setProperty('weblogic.security.CustomTrustKeyStoreType', 'PKCS12')
System.setProperty('weblogic.security.CustomTrustKeyStorePassPhrase', ks)
connect(cred['username'], cred['password'], 't3s://%s:%s' % (E['ADMIN_HOST'], E['ADMIN_PORT']))
n = E['SERVER_NAME']; h = E['SERVER_HOST']
edit(); startEdit(120000, 300000, 'true'); cd('/')
if getMBean('/Servers/' + n) is None:
    s = cmo.createServer(n)
    s.setListenAddress(h); s.setListenPortEnabled(False); s.setAdministrationPort(int(E['MS_ADMIN_PORT']))
    s.setKeyStores('CustomIdentityAndCustomTrust')
    s.setCustomIdentityKeyStoreFileName(S + 'identity.p12'); s.setCustomIdentityKeyStoreType('PKCS12')
    s.setCustomIdentityKeyStorePassPhrase(ks)
    s.setCustomTrustKeyStoreFileName(S + 'trust.p12'); s.setCustomTrustKeyStoreType('PKCS12')
    s.setCustomTrustKeyStorePassPhrase(ks)
    ssl = s.getSSL(); ssl.setEnabled(True); ssl.setListenPort(int(E['MS_PORT']))
    ssl.setServerPrivateKeyAlias('wls-identity'); ssl.setServerPrivateKeyPassPhrase(ks)
    m = cmo.createUnixMachine('machine-' + n); nm = m.getNodeManager()
    nm.setNMType('SSL'); nm.setListenAddress(h); nm.setListenPort(int(E['NM_PORT']))
    s.setMachine(m); s.setCluster(getMBean('/Clusters/' + E['CLUSTER_NAME']))
    print('Registered ' + n)
else:
    # Do not silently accept a changed port/host on an existing server.
    s = getMBean('/Servers/' + n)
    if s.getListenAddress() != h or s.getAdministrationPort() != int(E['MS_ADMIN_PORT']) or s.getSSL().getListenPort() != int(E['MS_PORT']) or s.getMachine().getNodeManager().getListenPort() != int(E['NM_PORT']):
        cancelEdit('y'); disconnect(); raise Exception('Existing server configuration differs; use an approved WebLogic change procedure')
save(); activate(block='true'); disconnect(); exit()
