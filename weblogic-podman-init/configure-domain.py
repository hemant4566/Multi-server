import os
if os.environ["WLS_ROLE"] == "admin":
    # Executed by Oracle WLST (Jython), not host Python.
    import os
    E = os.environ
    S = '/run/secrets/'
    def sec(name):
        f = open(S + name)
        try: return f.read().strip()
        finally: f.close()
    cred = dict([line.strip().split('=',1) for line in sec('wls_admin').splitlines() if '=' in line])
    ks = sec('keystore_password')
    name = E['ADMIN_NAME']
    readTemplate('/u01/oracle/wlserver/common/templates/wls/wls.jar')
    setOption('DomainName', E['DOMAIN_NAME'])
    setOption('ServerStartMode', 'secure')
    cd('/Security/base_domain/User/weblogic')
    cmo.setName(cred['username']); cmo.setPassword(cred['password'])
    cd('/'); set('AdministrationPort', int(E['ADMIN_PORT'])); set('AdministrationPortEnabled', 'true')
    cd('/SecurityConfiguration/base_domain')
    set('NodeManagerUsername', cred['username']); set('NodeManagerPasswordEncrypted', cred['password'])
    cd('/'); create(E['CLUSTER_NAME'], 'Cluster')
    cd('/Clusters/' + E['CLUSTER_NAME']); set('ClusterMessagingMode', 'unicast')
    cd('/Servers/AdminServer')
    if name != 'AdminServer':
        set('Name', name)
        cd('/Servers/' + name)
    set('ListenAddress', E['ADMIN_HOST']); set('ListenPortEnabled', 'false')
    set('KeyStores', 'CustomIdentityAndCustomTrust')
    set('CustomIdentityKeyStoreFileName', S + 'identity.jks'); set('CustomIdentityKeyStoreType', 'JKS')
    set('CustomIdentityKeyStorePassPhraseEncrypted', ks)
    set('CustomTrustKeyStoreFileName', S + 'trust.jks'); set('CustomTrustKeyStoreType', 'JKS')
    set('CustomTrustKeyStorePassPhraseEncrypted', ks)
    create(name, 'SSL'); cd('SSL/' + name)
    set('Enabled', 'true'); set('ListenPort', int(E['ADMIN_SSL_PORT']))
    set('ServerPrivateKeyAlias', E['KEY_ALIAS']); set('ServerPrivateKeyPassPhraseEncrypted', ks)
    cd('/'); set('AdminServerName', name)
    create('weblogic-remote-console', 'AppDeployment')
    cd('/AppDeployments/weblogic-remote-console')
    set('SourcePath', '/u01/oracle/wlserver/server/lib/wls-remote-console.war'); set('StagingMode', 'nostage')
    assign('AppDeployment', 'weblogic-remote-console', 'Target', name)
    writeDomain('/u01/oracle/user_projects/domains/' + E['DOMAIN_NAME']); closeTemplate()
    print('Secured domain created'); exit()
else:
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
    System.setProperty('weblogic.security.CustomTrustKeyStoreFileName', S + 'trust.jks')
    System.setProperty('weblogic.security.CustomTrustKeyStoreType', 'JKS')
    System.setProperty('weblogic.security.CustomTrustKeyStorePassPhrase', ks)
    connect(cred['username'], cred['password'], 't3s://%s:%s' % (E['ADMIN_HOST'], E['ADMIN_PORT']))
    n = E['SERVER_NAME']; h = E['SERVER_HOST']
    edit(); startEdit(120000, 300000, 'true'); cd('/')
    if getMBean('/Servers/' + n) is None:
        s = cmo.createServer(n)
        s.setListenAddress(h); s.setListenPortEnabled(False); s.setAdministrationPort(int(E['MS_ADMIN_PORT']))
        s.setKeyStores('CustomIdentityAndCustomTrust')
        s.setCustomIdentityKeyStoreFileName(S + 'identity.jks'); s.setCustomIdentityKeyStoreType('JKS')
        s.setCustomIdentityKeyStorePassPhrase(ks)
        s.setCustomTrustKeyStoreFileName(S + 'trust.jks'); s.setCustomTrustKeyStoreType('JKS')
        s.setCustomTrustKeyStorePassPhrase(ks)
        ssl = s.getSSL(); ssl.setEnabled(True); ssl.setListenPort(int(E['MS_PORT']))
        ssl.setServerPrivateKeyAlias(E['KEY_ALIAS']); ssl.setServerPrivateKeyPassPhrase(ks)
        m = cmo.createUnixMachine('machine-' + n); nm = m.getNodeManager()
        nm.setNMType('SSL'); nm.setListenAddress(h); nm.setListenPort(int(E['NM_PORT']))
        s.setMachine(m); s.setCluster(getMBean('/Clusters/' + E['CLUSTER_NAME']))
        print('Registered ' + n)
    else:
        # Do not silently accept a changed port/host on an existing server.
        s = getMBean('/Servers/' + n)
        if s.getListenAddress() != h or s.getAdministrationPort() != int(E['MS_ADMIN_PORT']) or s.getSSL().getListenPort() != int(E['MS_PORT']) or s.getMachine().getNodeManager().getListenPort() != int(E['NM_PORT']):
            cancelEdit('y'); disconnect(); raise Exception('Existing server configuration differs; use an approved WebLogic change procedure')
    save(); activate(block='true')
    nmEnroll(E['D'], E['NODEMGR_HOME'])
    disconnect(); exit()
