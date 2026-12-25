import hashlib
import os
import pathlib
import plistlib
import stat
import struct
import tempfile
import unittest

import verify_ios_binary as v
from verify_probe_bundle import validate

HERE = pathlib.Path(__file__).resolve().parent
MANIFEST = HERE.parent / "ios-scene-adapter" / "SceneManifest.plist"
ID = "org.example.rgbprobe"
NAME = "TMLIRGBProbe"


class AppChecks(unittest.TestCase):
    """Synthetic metadata only; never execute the fixture."""
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.app = pathlib.Path(t.name) / (NAME + ".app")
        self.app.mkdir()
        self.exe = self.app / NAME
        self.plist = self.app / "Info.plist"
        data = (HERE / "RGBProbe-Info.plist.in").read_text().replace('${MACOSX_BUNDLE_GUI_IDENTIFIER}',ID)
        self.info = plistlib.loads(data.encode())
        self.plist.write_bytes(plistlib.dumps(self.info))
        self.macho(2)
    def macho(self, platform):
        raw = (struct.pack("<8I",0xFEEDFACF, v.CPU_ARM64,0,v.MH_EXECUTE,1,24,0,0)
               + struct.pack("<6I",v.LC_BUILD_VERSION,24,platform,15<<16,(26<<16)|(5<<8),0))
        self.exe.write_bytes(raw)
        self.exe.chmod(0o755)
        self.digest = hashlib.sha256(raw).hexdigest()
    def check(self):
        return validate(self.app, ID, self.digest, MANIFEST)
    def test_metadata_only(self):
        r=self.check()
        self.assertFalse(any(r[k] for k in ["deviceRunVerified","jitVerified","gameReady","graphicsPresentationVerified"]))
    def test_simulator_rejected(self):
        self.macho(7)
        with self.assertRaises(ValueError): self.check()
    def test_other_binary_rejected(self):
        self.digest="0"*64
        with self.assertRaises(ValueError): self.check()
    def test_extraneous_file_rejected(self):
        (self.app/"unexpected").write_text("test")
        with self.assertRaises(ValueError): self.check()
    def test_broken_manifest_rejected(self):
        self.info["UIApplicationSceneManifest"]={}
        self.plist.write_bytes(plistlib.dumps(self.info))
        with self.assertRaises(ValueError): self.check()
    def test_executable_mode_rejected(self):
        self.exe.chmod(0o644)
        with self.assertRaises(ValueError): self.check()
    def test_symlink_rejected(self):
        target=self.app.parent/"outside"
        self.exe.rename(target)
        self.exe.symlink_to(target)
        with self.assertRaises(ValueError): self.check()
