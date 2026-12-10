import pathlib, shutil, subprocess, tempfile, unittest
ROOT=pathlib.Path(__file__).resolve().parents[1]
class OfflineTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(); self.p=pathlib.Path(self.tmp.name)/'project'
        shutil.copytree(ROOT,self.p,ignore=shutil.ignore_patterns('__pycache__','runtime','export','secrets'))
    def tearDown(self): self.tmp.cleanup()
    def cmd(self,*args):
        return subprocess.run([str(self.p/'wls-compose'),*args],capture_output=True,text=True,cwd=self.p)
    def edit(self,file,old,new):
        p=self.p/file; p.write_text(p.read_text().replace(old,new))
    def test_defaults(self): self.assertEqual(self.cmd('validate').returncode,0)
    def test_custom_names_ports(self):
        self.edit('domain.properties','ADMIN_NAME=AdminServer','ADMIN_NAME=CustomAdmin')
        self.edit('domain.properties','ADMIN_PORT=7001','ADMIN_PORT=10001')
        r=self.cmd('render','admin'); self.assertEqual(r.returncode,0); self.assertIn('CustomAdmin',r.stdout); self.assertIn('10001',r.stdout)
    def test_duplicate_port(self):
        self.edit('servers/ms2.env','MS_PORT=8002','MS_PORT=8001'); r=self.cmd('validate'); self.assertNotEqual(r.returncode,0); self.assertIn('Duplicate port',r.stderr)
    def test_invalid_port(self):
        self.edit('servers/ms1.env','MS_PORT=8001','MS_PORT=80'); self.assertNotEqual(self.cmd('validate').returncode,0)
    def test_add_server(self):
        r=self.cmd('add-server','Worker_3','--port','8003','--admin-port','9003','--nm-port','5558'); self.assertEqual(r.returncode,0,r.stderr); self.assertEqual(self.cmd('validate').returncode,0)
    def test_add_duplicate(self): self.assertNotEqual(self.cmd('add-server','ms1','--port','8003','--admin-port','9003','--nm-port','5558').returncode,0)
    def test_multi_mode(self):
        self.edit('domain.properties','MODE=single','MODE=multi'); self.edit('domain.properties','ADMIN_HOST=\n','ADMIN_HOST=admin.example.com\n')
        self.edit('servers/ms1.env','MS_HOST=\n','MS_HOST=node1.example.com\n'); self.edit('servers/ms2.env','MS_HOST=\n','MS_HOST=node2.example.com\n'); self.assertEqual(self.cmd('validate').returncode,0)
    def test_security_template(self):
        for f in ['podman-compose.yml','podman-compose.multi.yml']:
            s=(self.p/f).read_text(); self.assertIn('cap_drop: [ALL]',s); self.assertIn('no-new-privileges:true',s); self.assertIn('/run/secrets:ro,Z',s); self.assertNotIn('privileged: true',s); self.assertNotIn('label=disable',s)
if __name__=='__main__': unittest.main()
