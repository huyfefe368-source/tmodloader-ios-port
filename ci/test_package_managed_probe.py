# Synthetic packaging tests only; not device or runtime evidence.
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
import zipfile
from unittest.mock import patch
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

def macho_with_string(kind, command, value, platform=2, minos=15<<16):
    offset=24 if command==0xd else 12
    raw=value.encode()+bytes(1)
    size=(offset+len(raw)+7)&~7
    meta=struct.pack('<3I',command,size,offset).ljust(offset,bytes(1))+raw
    meta=meta.ljust(size,bytes(1))
    return (struct.pack('<8I',0xfeedfacf,0x0100000c,0,kind,2,24+size,0,0)+
        struct.pack('<6I',0x32,24,platform,minos,26<<16,0)+meta)

class FrameworkPackagingTests(unittest.TestCase):
    def setUp(self):
        x=PackageTests('test_good');x.setUp();self.addCleanup(x.doCleanups)
        self.x=x;self.source=x.base/m.FW
        self.embed=x.app/'Frameworks'/m.FW
        self.impl=macho_with_string(6,0xd,m.FRAMEWORK_INSTALL_NAME)
        cfg={'CFBundleIdentifier':'org.tmli.lab.fna3d.framework','CFBundlePackageType':'FMWK','CFBundleExecutable':'FNA3D'}
        for p in (self.source,self.embed):
            p.mkdir(parents=True);(p/'FNA3D').write_bytes(self.impl)
            (p/'Info.plist').write_bytes(plistlib.dumps(cfg))
        (x.app/'DeviceProbe').write_bytes(macho_with_string(2,0x8000001c,'@executable_path/Frameworks'))
        self.native={'project-MIT.txt':b'native test notice'}
        # The native notice module verifies the real upstream pins; this
        # synthetic stub exercises combined package namespacing/provenance.
        f=patch('package_rgb_probe.notices',return_value=(self.native,{},b'native test inventory'))
        f.start();self.addCleanup(f.stop)
        self.notices=m.ROOT/'runtime/device-probe-notices'
    def build(self,**kwargs):
        x=self.x
        return m.package(x.app,x.f,'a'*40,x.base/'out',self.notices,
            framework=self.source,native_deps=x.base/'deps',**kwargs)
    def test_package(self):
        r=self.build();self.assertTrue(r['fnaFrameworkPackaged'])
        self.assertEqual(m.FNA_NAME,r['artifact'])
        with zipfile.ZipFile(self.x.base/'out'/r['artifact']) as z:
            b=m.BASE+'ThirdPartyNotices/'
            self.assertEqual(z.read(m.BASE+'Frameworks/'+m.FW+'/FNA3D'),self.impl)
            self.assertEqual(z.read(b+'Native/project-MIT.txt'),self.native['project-MIT.txt'])
            self.assertEqual(z.read(b+'Managed/project-MIT.txt'),(self.notices/'project-MIT.txt').read_bytes())
            rep=json.loads(z.read(b+'BUILD-PROVENANCE.json'))
            self.assertEqual(rep['embeddedFrameworkSHA256'],m.sha(self.impl))
            self.assertFalse(rep['managedFnaDeviceVerified'])
            self.assertFalse(rep['sdl2SceneAdapterApplied'])
    def gpu_fixture(self):
        ev=self.x.base/'audit';ev.mkdir()
        names=sorted(m.GPU_EXPORTS)
        from test_managed_gpu_metadata import gpu_image
        (self.x.app/'DeviceProbe.dll').write_bytes(gpu_image())
        source_names=('WindowHost.c','FNA3D_Driver_Vulkan.c','SDL_uikitwindow.m','SDL_uikitappdelegate.m',
                      'SDL_uikitvulkan.m','SDL_uikit_managed_scene.inc','SDL_uikit_managed_phase.h')
        (ev/'gpu-source-provenance.json').write_text(json.dumps(dict(managedGpuBuild=True,
            sceneAdapterApplied=True,deviceRunProven=False,sourceSHA256={k:'1'*64 for k in source_names})))
        (ev/'framework.json').write_text(json.dumps(dict(frameworkSHA256=m.sha(self.impl),
            managedGpuBuild=True,gpuBridgeVerifiedExportCount=9,gpuBridgeVerifiedExports=names,
            deviceExecutionVerified=False)))
        (ev/'framework-nm.txt').write_text(''.join(f'{i:016x} T _{n}\n' for i,n in enumerate(names,1)))
        (ev/'framework-exports.txt').write_text(''.join(f'0x{i:08X} _{n}\n' for i,n in enumerate(names,1)))
        return ev
    def test_gpu_case(self):
        ev=self.gpu_fixture()
        r=self.build(managed_gpu=True,embedded_gpu_evidence=ev)
        self.assertEqual(r['artifact'],m.GPU_NAME)
        self.assertFalse(r['physicalDeviceRunVerified'])
        self.assertFalse(r['gameReady'])
        self.assertFalse(r['nativeJitVerified'])
        self.assertTrue(r['managedGpuIntegrationPackaged'])
        self.assertNotIn('share only', (self.x.base/'out'/'README.txt').read_text())
        with zipfile.ZipFile(self.x.base/'out'/r['artifact']) as z:
            rep=json.loads(z.read(m.BASE+'ThirdPartyNotices/BUILD-PROVENANCE.json'))
        self.assertTrue(rep['sdl2SceneAdapterApplied'])
        self.assertEqual(rep['compiledManagedAssemblySHA256'],m.sha((self.x.app/'DeviceProbe.dll').read_bytes()))
        self.assertIn('GpuSceneSession',rep['compiledManagedMetadataMarkers'])
        self.assertIn('MODIFIED',rep['noticeScope'])
        self.assertFalse(rep['managedGpuFrameOnDeviceVerified'])
        self.assertEqual(rep['verifiedLocalGpuExports'],sorted(m.GPU_EXPORTS))
        self.assertEqual(rep['embeddedVerificationSHA256'],{p.name:m.sha(p.read_bytes()) for p in ev.iterdir()})
    def test_gpu_mode_and_evidence_required_together(self):
        ev=self.gpu_fixture()
        for kws in [dict(managed_gpu=True),dict(embedded_gpu_evidence=ev)]:
            with self.subTest(kws=kws),self.assertRaisesRegex(ValueError,'requires'):self.build(**kws)
        with self.assertRaisesRegex(ValueError,'requires'):
            x=self.x
            m.package(x.app,x.f,'a'*40,x.base/'out',self.notices,managed_gpu=True,embedded_gpu_evidence=ev)
    def test_gpu_native_evidence_alone_cannot_label_managed_app(self):
        ev=self.gpu_fixture();(self.x.app/'DeviceProbe.dll').write_bytes(b'MZ'+bytes(64))
        with self.assertRaises(ValueError):self.build(managed_gpu=True,embedded_gpu_evidence=ev)
    def test_gpu_requires_source_modification_evidence(self):
        ev=self.gpu_fixture();p=ev/'gpu-source-provenance.json';d=json.loads(p.read_text())
        d['sceneAdapterApplied']=False;p.write_text(json.dumps(d))
        with self.assertRaisesRegex(ValueError,'input evidence'):self.build(managed_gpu=True,embedded_gpu_evidence=ev)
    def test_gpu_audit_bound_to_image(self):
        ev=self.gpu_fixture();p=ev/'framework.json'
        d=json.loads(p.read_text());d['frameworkSHA256']='a'*64;p.write_text(json.dumps(d))
        with self.assertRaisesRegex(ValueError,'does not match'):
            self.build(managed_gpu=True,embedded_gpu_evidence=ev)
    def test_gpu_nonzero_defined_unambiguous_exports(self):
        ev=self.gpu_fixture();n=sorted(m.GPU_EXPORTS)[0]
        for fname,kind in [('framework-nm.txt','nm'),('framework-exports.txt','trie')]:
            p=ev/fname;baseline=p.read_text();first,*rest=baseline.splitlines(keepends=True)
            invalid=([f'00000000 T _{n}\n',f'00000342 U _{n}\n'] if kind=='nm'
                     else [f'0x00000000 _{n}\n',f'0x00000342 _{n} [re-export]\n'])
            for bad in [*invalid,'',first+first]:
                p.write_text(bad+''.join(rest))
                with self.subTest(kind=kind,bad=bad),self.assertRaisesRegex(ValueError,'local GPU export'):
                    self.build(managed_gpu=True,embedded_gpu_evidence=ev)
            p.write_text(baseline)
    def test_baseline_rejects_framework(self):
        with self.assertRaises(ValueError):self.x.pack()
    def test_extra_framework_member(self):
        (self.embed/'Anything').write_bytes(b'not allowed')
        with self.assertRaises(ValueError):self.build()
    def test_mismatched_embedded_binary(self):
        (self.embed/'FNA3D').write_bytes(self.impl+b'altered')
        with self.assertRaisesRegex(ValueError,'differ'):self.build()
    def test_unexpected_framework_name(self):
        (self.embed.parent/'Unexpected.framework').mkdir()
        with self.assertRaises(ValueError):self.build()
    def test_simulator_framework(self):
        for p in (self.embed,self.source):
            (p/'FNA3D').write_bytes(macho_with_string(6,0xd,m.FRAMEWORK_INSTALL_NAME,platform=7))
        with self.assertRaises(ValueError):self.build()
    def test_install_name(self):
        for p in (self.embed,self.source):
            (p/'FNA3D').write_bytes(macho_with_string(6,0xd,'/tmp/unreviewed'))
        with self.assertRaisesRegex(ValueError,'install name'):self.build()
    def test_missing_runpath(self):
        (self.x.app/'DeviceProbe').write_bytes(macho())
        with self.assertRaisesRegex(ValueError,'runpath'):self.build()
    def test_info_identity(self):
        (self.embed/'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable':'Another'}))
        with self.assertRaisesRegex(ValueError,'identity'):self.build()
    def test_symlink_framework(self):
        saved=self.x.base/'backup';self.embed.rename(saved);self.embed.symlink_to(saved)
        with self.assertRaises(ValueError):self.build()
    def test_wrong_managed_license_manifest(self):
        self.notices=self.x.n
        with self.assertRaisesRegex(ValueError,'wrong managed inventory'):self.build()
