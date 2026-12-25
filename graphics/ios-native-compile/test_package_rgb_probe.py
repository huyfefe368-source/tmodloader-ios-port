"""Synthetic ZIP and Mach-O metadata fixtures; never executable test payloads."""
import hashlib
import json
import pathlib
import plistlib
import stat
import struct
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import package_rgb_probe as pkg
import verify_ios_binary as v

HERE=pathlib.Path(__file__).resolve().parent
ID="org.example.rgbprobe"
COMMIT="1"*40


class PackageTests(unittest.TestCase):
    def setUp(self):
        t=tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.root=pathlib.Path(t.name)
        self.repo=self.root/"source"
        cfg=self.repo/"graphics/ios-native-compile"
        cfg.mkdir(parents=True)
        scene=self.repo/"graphics/ios-scene-adapter"
        scene.mkdir()
        (scene/"SceneManifest.plist").write_bytes((HERE.parent/"ios-scene-adapter/SceneManifest.plist").read_bytes())
        self.deps=self.root/"deps"
        self.deps.mkdir()
        self.license=self.deps/"license.txt"
        self.license.write_text("fixture license text")
        self.notice_folder=cfg/"probe-notices"
        self.notice_folder.mkdir()
        self.notice=self.notice_folder/"Fixture-LICENSE.txt"
        self.notice.write_bytes(self.license.read_bytes())
        self.lock={"licenses":[{"source":"fixture verified dependency input: license.txt (archive SHA256 "+"0"*64+")",
          "filename":self.notice.name,"size":self.notice.stat().st_size,
          "sha256":pkg.sha(self.notice.read_bytes())}]}
        self.lockpath=self.notice_folder/"provenance.json"
        self.lockpath.write_text(json.dumps(self.lock))
        self.manifest_patch=patch.object(pkg,"NOTICE_MANIFEST_SHA",pkg.sha(self.lockpath.read_bytes()))
        self.manifest_patch.start();self.addCleanup(self.manifest_patch.stop)
        count_patch=patch.object(pkg,"NOTICE_COUNT",1)
        count_patch.start();self.addCleanup(count_patch.stop)
        (cfg/"ios-native-deps.lock.json").write_text('{"assets":[]}')
        self.bundle=self.root/(pkg.NAME+".app")
        self.bundle.mkdir()
        p=(HERE/"RGBProbe-Info.plist.in").read_text().replace('${MACOSX_BUNDLE_GUI_IDENTIFIER}',ID)
        (self.bundle/"Info.plist").write_bytes(plistlib.dumps(plistlib.loads(p.encode())))
        raw=(struct.pack("<8I",0xFEEDFACF,v.CPU_ARM64,0,v.MH_EXECUTE,1,24,0,0)+
             struct.pack("<6I",v.LC_BUILD_VERSION,24,2,15<<16,(26<<16)|(5<<8),0))
        self.exe=self.bundle/pkg.NAME
        self.exe.write_bytes(raw)
        self.exe.chmod(0o755)
        self.expected=pkg.sha(raw)
        self.out=self.root/"package"
        self.evidence=self.root/"evidence"

    def make(self, **opts):
        return pkg.package(self.bundle,self.deps,self.out,ID,self.expected,COMMIT,
                           repository=self.repo,evidence=self.evidence,**opts)

    def test_exact_regular_payload(self):
        result=self.make()
        self.assertFalse(any(result[k] for k in ["deviceRunVerified","deviceJitVerified","gameReady","developmentSigningVerified"]))
        ipa=self.out/pkg.PACKAGE
        self.assertEqual(result["sha256"],pkg.sha(ipa.read_bytes()))
        with zipfile.ZipFile(ipa) as z:
            self.assertEqual(set(z.namelist()),set(pkg.DIRECTORIES)|{
              pkg.BASE+"Info.plist",pkg.BASE+pkg.NAME,pkg.NOTICE+"Fixture-LICENSE.txt",
              pkg.NOTICE+"README.txt",pkg.NOTICE+"PROVENANCE.json",pkg.NOTICE+"LICENSE-PROVENANCE.json"})
            self.assertEqual(z.read(pkg.BASE+pkg.NAME),self.exe.read_bytes())
            self.assertEqual(z.getinfo(pkg.BASE+pkg.NAME).external_attr>>16,stat.S_IFREG|0o755)
            self.assertEqual(z.read(pkg.NOTICE+"Fixture-LICENSE.txt"),self.license.read_bytes())
            self.assertEqual(json.loads(z.read(pkg.NOTICE+"PROVENANCE.json"))["sourceCommit"],COMMIT)
            self.assertIsNone(z.testzip())

    def test_tampered_binary_rejected(self):
        self.exe.write_bytes(self.exe.read_bytes()+b"tampered")
        with self.assertRaises(ValueError):self.make()
        self.assertFalse(self.out.exists())

    def test_extra_app_member_rejected(self):
        (self.bundle/"Terraria.exe").write_bytes(b"metadata fixture")
        with self.assertRaises(ValueError):self.make()

    def test_license_digest_fail_closed(self):
        self.license.write_text("wrong text")
        with self.assertRaises(ValueError):self.make()
        self.assertFalse(self.out.exists())

    def test_symlink_input_rejected(self):
        original=self.deps/"other.txt"
        self.license.rename(original)
        self.license.symlink_to(original)
        with self.assertRaises(ValueError):self.make()

    def test_tampered_license_manifest_fails(self):
        self.lockpath.write_text('{"licenses":[]}')
        with self.assertRaises(ValueError):self.make()

    def test_tampered_committed_notice_fails(self):
        self.notice.write_text("changed")
        with self.assertRaises(ValueError):self.make()

    def test_extra_notice_file_rejected(self):
        (self.notice_folder/"wrong.txt").write_text("extra")
        with self.assertRaises(ValueError):self.make()

    def test_output_never_in_repository_or_evidence(self):
        for out in [self.repo/"package",self.evidence/"package"]:
            self.out=out
            with self.assertRaises(ValueError):self.make()

    def test_no_overwrite_of_existing_package(self):
        self.out.mkdir()
        marker=self.out/"existing"
        marker.write_text("untouched")
        with self.assertRaises(FileExistsError):self.make()
        self.assertEqual(marker.read_text(),"untouched")
