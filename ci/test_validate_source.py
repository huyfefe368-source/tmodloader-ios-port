#!/usr/bin/env python3
"""Portable tests of the public-source safety gate using original tiny fixtures."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from validate_source import (
    EXPECTED_POLICY, MANIFEST, UPSTREAM_POLICY, validate,
)


class SourceGateTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.manifest = {
            "schemaVersion": 1,
            "xcode": {
                "project": "app/Fixture.xcodeproj", "scheme": "Fixture",
                "product": "Fixture.app", "testTarget": "FixtureTests",
            },
            "upstreamLock": "research/upstream.lock.json",
            "artifactPolicy": dict(EXPECTED_POLICY),
            "resources": [],
        }
        self.put("app/Fixture.swift", "import Foundation\n")
        self.put("app/Fixture.xcodeproj/project.pbxproj", "// fixture only\n")
        self.put("app/Fixture.xcodeproj/xcshareddata/xcschemes/Fixture.xcscheme",
                 '<Scheme><BuildAction/><TestAction><Testables><TestableReference><BuildableReference BlueprintName="FixtureTests"/></TestableReference></Testables></TestAction></Scheme>')
        self.put_json("research/upstream.lock.json", {
            "schemaVersion": 1,
            "upstream": {"repository": "https://github.com/tModLoader/tModLoader",
                         "releaseTag": "v0-fixture", "commit": "a"*40},
            "policy": dict(UPSTREAM_POLICY),
        })
        self.write_manifest()

    def put(self, rel, contents):
        p = self.root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(contents, bytes):
            p.write_bytes(contents)
        else:
            p.write_text(contents, encoding="utf-8")
        return p

    def put_json(self, rel, obj):
        return self.put(rel, json.dumps(obj))

    def write_manifest(self):
        self.put_json(MANIFEST, self.manifest)

    def result(self):
        return validate(self.root, False)

    def assert_bad(self, message):
        errors, _, _ = self.result()
        self.assertTrue(errors, "invalid fixture passed")
        self.assertTrue(any(message in x for x in errors), errors)

    def test_valid_source_only(self):
        self.assertEqual(self.result(), ([], 5, 0))

    def test_missing_manifest(self):
        (self.root / MANIFEST).unlink()
        self.assert_bad("source manifest")

    def test_fails_on_proprietary_payload_extension(self):
        self.put("imports/Terraria.XNB", b"synthetic test bytes")
        self.assert_bad("compiled/game/archive/signing")

    def test_fails_on_data_directory_even_with_text_file(self):
        self.put("Content/readme.txt", "synthetic fixture sees forbidden folder")
        self.assert_bad("game-data")

    def test_fails_on_credential_filename_without_reading_value(self):
        self.put("development/team.P12", b"dummy fixture not a real credential")
        self.assert_bad("compiled/game/archive/signing")
        self.put(".env", "dummy fixture not a real credential")
        self.assert_bad("credential/personal")

    def test_fails_on_entitlements_file(self):
        self.put("app/Fixture.entitlements", "<plist/>")
        self.assert_bad("compiled/game/archive/signing")

    def test_archive_disguised_as_text(self):
        self.put("notes.txt", b"PK\x03\x04 synthetic signature")
        self.assert_bad("archive/executable binary signature")

    def test_rejects_symlink(self):
        (self.root / "link.swift").symlink_to(self.root / "app/Fixture.swift")
        self.assert_bad("symlink")

    def test_case_collision(self):
        p = self.put("app/fixture.SWIFT", "import Foundation\n")
        if p.samefile(self.root / "app/Fixture.swift"):
            self.skipTest("filesystem already treats filename case as identical")
        self.assert_bad("case-insensitive duplicate")

    def test_unlisted_resource(self):
        self.put("app/icon.svg", '<svg xmlns="http://www.w3.org/2000/svg"/>')
        self.assert_bad("unlisted media")

    def test_resource_manifest_checksum_and_license(self):
        p = self.put("app/icon.svg", '<svg xmlns="http://www.w3.org/2000/svg"/>')
        entry = {"path": "app/icon.svg", "sha256": hashlib.sha256(p.read_bytes()).hexdigest(),
                 "license": "MIT", "origin": "Original synthetic fixture"}
        self.manifest["resources"] = [entry]
        self.write_manifest()
        self.assertEqual(self.result(), ([], 6, 1))
        p.write_text('<svg/>')
        self.assert_bad("SHA-256 mismatch")
        entry["license"] = "Restricted"
        self.write_manifest()
        self.assert_bad("redistributable license")

    def test_manifest_rejects_path_traversal(self):
        self.manifest["resources"] = [{"path": "../icon.svg", "sha256": "a"*64,
                                       "license": "MIT", "origin": "fixture"}]
        self.write_manifest()
        self.assert_bad("invalid relative path")

    def test_missing_shared_test_target(self):
        p = self.root / "app/Fixture.xcodeproj/xcshareddata/xcschemes/Fixture.xcscheme"
        p.write_text("<Scheme><BuildAction/></Scheme>")
        self.assert_bad("lacks XCTest target")

    def test_policy_does_not_allow_jit_or_installation_claims(self):
        self.manifest["artifactPolicy"]["physicalDeviceJitVerified"] = True
        self.write_manifest()
        self.assert_bad("artifact policy")
        self.manifest["artifactPolicy"]["physicalDeviceJitVerified"] = 0
        self.write_manifest()
        self.assert_bad("artifact policy")

    def test_upstream_pin_and_ownership_guard(self):
        p = self.root / "research/upstream.lock.json"
        lock = json.loads(p.read_text())
        lock["upstream"]["commit"] = "main"
        self.put_json("research/upstream.lock.json", lock)
        self.assert_bad("immutable 40-hex")
        lock["upstream"]["commit"] = "b"*40
        lock["policy"]["retainUpstreamOwnershipChecks"] = False
        self.put_json("research/upstream.lock.json", lock)
        self.assert_bad("retain ownership checks")

    def test_asset_catalog_missing_filename(self):
        self.put_json("app/Assets.xcassets/Icon.imageset/Contents.json",
                      {"images": [{"filename": "icon.png"}], "info": {"version": 1}})
        self.assert_bad("missing source asset")

    def test_duplicate_json_keys(self):
        self.put(MANIFEST, '{"schemaVersion":1,"schemaVersion":1}')
        self.assert_bad("duplicate JSON key")

    def test_invalid_plist(self):
        self.put("app/Info.plist", "not a plist")
        self.assert_bad("invalid source metadata")


if __name__ == "__main__":
    unittest.main()
