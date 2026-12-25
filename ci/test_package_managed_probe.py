# Synthetic packaging tests only; not device or runtime evidence.
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
import zipfile
import package_managed_probe as m

def macho(platform=2,minos=15<<16,kind=2):
    return struct.pack('<8I6I',0xfeedfacf,0x0100000c,0,kind,1,24,0,0,0x32,24,platform,minos,27<<16,0)
class PackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
        self.base=Path(self.tmp.name);self.app=self.base/'DeviceProbe.app';self.app.mkdir()
        self.cfg={'CFBundleSupportedPlatforms':['iPhoneOS'],'CFBundleExecutable':'DeviceProbe','CFBundleIdentifier':'org.tmlios.compatprobe','MinimumOSVersion':'15.0','UIFileSharingEnabled':True,'LSSupportsOpeningDocumentsInPlace':True}
        self.plist();(self.app/'DeviceProbe').write_bytes(macho())
        for lib in ['DeviceProbe','TmlIos.ManagedBoundary','Microsoft.iOS','System.Private.CoreLib']:
            (self.app/(lib+'.dll')).write_bytes(b'fixture-metadata')
        self.f=self.base/'fixture';self.f.write_bytes(b'original-IL-placeholder')
        (self.app/'managed-fixture.ilbin').write_bytes(self.f.read_bytes())
        (self.app/'managed-fixture.sha256').write_text(m.sha(self.f.read_bytes())+'\n')
        self.n=self.base/'notices';self.n.mkdir();rows=[]
        for i in range(5):
            name=f'test-license-{i}.txt';b=f'original synthetic notice {i}'.encode()
            (self.n/name).write_bytes(b);rows.append({'filename':name,'size':len(b),'sha256':m.sha(b)})
        (self.n/'provenance.json').write_text(json.dumps({'sdk':'10.0.302','workloadSet':'10.0.302.0','licenses':rows}))
    def plist(self): (self.app/'Info.plist').write_bytes(plistlib.dumps(self.cfg))
    def pack(self):return m.package(self.app,self.f,'a'*40,self.base/'out',self.n)
    def test_good(self):
        report=self.pack();self.assertFalse(report['nativeJitVerified']);self.assertTrue(report['requiresDevelopmentSigning'])
        dest=self.base/'out';self.assertEqual({p.name for p in dest.iterdir()},{m.NAME,'README.txt','SHA256SUMS.txt'})
        with zipfile.ZipFile(dest/m.NAME) as z:
            self.assertIsNone(z.testzip());self.assertEqual(z.read(m.BASE+'managed-fixture.ilbin'),self.f.read_bytes())
            self.assertEqual(z.getinfo(m.BASE+'DeviceProbe').external_attr>>16,0o100755)
            p=json.loads(z.read(m.BASE+'ThirdPartyNotices/BUILD-PROVENANCE.json'))
            self.assertFalse(p['gameReady']);self.assertEqual(len(p['noticeSHA256']),6)
    def test_license_manifest_toolchain_mismatch(self):
        path=self.n/'provenance.json';info=json.loads(path.read_text())
        info['workloadSet']='10.0.405.1';path.write_text(json.dumps(info))
        with self.assertRaisesRegex(ValueError, 'different toolchains'):self.pack()
    def test_device_vs_simulator(self):
        (self.app/'DeviceProbe').write_bytes(macho(platform=7))
        with self.assertRaises(ValueError):self.pack()
    def test_native_minimum(self):
        (self.app/'libSystem.Native.dylib').write_bytes(macho(minos=19<<16,kind=6))
        with self.assertRaises(ValueError):self.pack()
    def test_plist_minimum(self):
        self.cfg['MinimumOSVersion']='18.6.3';self.plist()
        with self.assertRaises(ValueError):self.pack()
    def test_mismatch_fixture(self):
        self.f.write_bytes(b'other')
        with self.assertRaises(ValueError):self.pack()
    def test_source_gate(self):
        for bad in ['Other.dll','embedded.mobileprovision','Terraria.exe','Debug.p12','README.md']:
            with self.subTest(bad=bad):
                p=self.app/bad;p.write_bytes(b'x')
                with self.assertRaises(ValueError):self.pack()
                p.unlink()
    def test_symlink(self):
        p=self.app/'System.Memory.dll';p.symlink_to(self.f)
        with self.assertRaises(ValueError):self.pack()
    def test_notices_fail_closed(self):
        (self.n/'test-license-1.txt').write_bytes(b'changed')
        with self.assertRaises(ValueError):self.pack()
    def test_report_storage(self):
        del self.cfg['UIFileSharingEnabled'];self.plist()
        with self.assertRaises(ValueError):self.pack()
    def test_no_overwrite(self):
        self.pack()
        with self.assertRaises(ValueError):self.pack()
