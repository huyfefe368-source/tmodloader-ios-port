"""Only fixture metadata validation; these tests do not execute any Apple code."""
import importlib.util
import pathlib
import plistlib
import struct
import tempfile
import unittest

here=pathlib.Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('check_fna_framework',here/'managed-abi/check-framework.py')
checker=importlib.util.module_from_spec(spec); spec.loader.exec_module(checker)

def image(kind=6,platform=2,minos=15<<16):
    return (struct.pack('<8I',0xFEEDFACF,0x0100000c,0,kind,1,24,0,0)+
            struct.pack('<6I',0x32,24,platform,minos,26<<16 | 5<<8,0))

class FrameworkMetadata(unittest.TestCase):
    def setUp(self):
        folder=tempfile.TemporaryDirectory(); self.addCleanup(folder.cleanup)
        self.fw=pathlib.Path(folder.name)/'FNA3D.framework'; self.fw.mkdir()
        plist=(here/'managed-abi/Framework-Info.plist.in').read_text().replace('${MACOSX_FRAMEWORK_IDENTIFIER}','org.tmli.lab.fna3d.framework').replace('${MACOSX_FRAMEWORK_SHORT_VERSION_STRING}','23.10.0').replace('${MACOSX_FRAMEWORK_BUNDLE_VERSION}','1')
        (self.fw/'Info.plist').write_text(plist); (self.fw/'FNA3D').write_bytes(image())
        self.install='fw:\n'+checker.name+'\n'
        self.libs='fw:\n'+checker.name+' (compatibility version 1.0.0)\n/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n'
    def check(self,nm=''):
        return checker.inspect(self.fw,self.install,self.libs,nm)
    def test_good_does_not_mark_execution(self):
        self.assertIs(self.check()['deviceExecutionVerified'],False)
    def test_platform_and_image_type(self):
        for raw in (image(platform=7),image(kind=2),image(minos=18<<16),b'wrong'):
            (self.fw/'FNA3D').write_bytes(raw)
            with self.assertRaises(ValueError): self.check()
    def test_unsafe_dependency(self):
        self.libs+='@rpath/unreviewed.dylib (compatibility version 1.0.0)\n'
        with self.assertRaises(ValueError): self.check()
    def test_unapproved_entrypoint(self):
        for sym in ('_main','_SDL_main'):
            with self.assertRaises(ValueError): self.check('0012 T '+sym+'\n')
    def test_unexpected_file_and_symlink(self):
        (self.fw/'App').touch()
        with self.assertRaises(ValueError): self.check()
        (self.fw/'App').unlink(); (self.fw/'App').symlink_to('FNA3D')
        with self.assertRaises(ValueError): self.check()
    def test_wrong_framework_id(self):
        self.install='fw:\n/Users/someone/build/FNA3D\n'
        with self.assertRaises(ValueError): self.check()
    def test_wrong_bundle_type(self):
        p=self.fw/'Info.plist'; data=plistlib.loads(p.read_bytes()); data['CFBundlePackageType']='APPL'; p.write_bytes(plistlib.dumps(data))
        with self.assertRaises(ValueError): self.check()

if __name__=='__main__':unittest.main()
