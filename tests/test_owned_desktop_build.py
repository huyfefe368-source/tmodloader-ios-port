# SPDX-License-Identifier: MIT
"""Synthetic metadata/path tests. No actual Terraria content or game execution."""
import argparse
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import os
import subprocess

spec = importlib.util.spec_from_file_location("owned", Path(__file__).resolve().parents[1] / "tools/owned_desktop_build.py")
owned = importlib.util.module_from_spec(spec)
spec.loader.exec_module(owned)

class BuildAudit(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name).resolve()
        self.game = self.root/"owner"
        self.release = self.root/"local-release"
        self.src = self.root/"upstream"
        self.out = self.root/"private-output"
        self.public = self.root/"public"
        for p in [self.game,self.release,self.src,self.out,self.public]:
            p.mkdir()
        self.put(self.game,"Terraria.exe")
        (self.game/"Content/Images").mkdir(parents=True)
        for name in owned.VERSIONED_FILES:
            self.put(self.game,name)
        self.fake_package(self.release)
        self.patch = patch.object(owned,"PUBLIC_ROOT",self.public)
        self.patch.start()
        self.addCleanup(self.patch.stop)
        # Synthetic fixtures run safely even in a public CI environment.
        self.ci = patch.dict(os.environ,{key:"false" for key in owned.CI_VARIABLES})
        self.ci.start()
        self.addCleanup(self.ci.stop)


    def put(self, root, rel, text="SYNTHETIC-NOT-A-BINARY"):
        p = root / rel
        p.parent.mkdir(parents=True,exist_ok=True)
        p.write_text(text)
        return p

    def fake_package(self, p):
        self.put(p,"tModLoader.dll")
        self.put(p,"tModLoader.runtimeconfig.json",json.dumps({"runtimeOptions":{"tfm":"net8.0"}}))
        self.put(p,"tModLoader.deps.json",json.dumps({"runtimeTarget":{"name":".NETCoreApp,Version=v8.0"}}))
        (p/"Libraries/Native").mkdir(parents=True)

    def args(self, release=False, build=False, confirm=False):
        return argparse.Namespace(owned_game_dir=str(self.game),
            release_dir=str(self.release) if release else None,
            source_checkout=None if release else str(self.src),
            private_output=None if release else str(self.out),
            build=build,confirm_owned_offline=confirm)

    def workspace_xml(self, output=None):
        # Match pinned WorkspaceInfo.cs's generated namespace, tools version,
        # XML declaration, harmless comment and four property leaves.
        return f"""<?xml version="1.0" encoding="utf-8"?>
<Project ToolsVersion="14.0" xmlns="{owned.WORKSPACE_NS}">
  <!-- This file will always be overwritten, do not edit it manually. -->
  <PropertyGroup>
    <BranchName>HEAD</BranchName>
    <CommitSHA>{owned.PIN}</CommitSHA>
    <TerrariaSteamPath>{self.game}</TerrariaSteamPath>
    <tModLoaderSteamPath>{output or self.out}</tModLoaderSteamPath>
  </PropertyGroup>
</Project>
"""

    def workspace(self, output=None):
        self.put(self.src,"src/WorkspaceInfo.targets",self.workspace_xml(output))
        for rel in owned.PROJECTS:
            self.put(self.src,rel)
            self.put(self.src,str(Path(rel).parent/"obj/project.assets.json"))
        self.put(self.src,"FNA/FNA.Core.csproj")

    def test_release_metadata_never_claims_jit_ownership_or_version(self):
        with patch.object(owned.subprocess,"run") as command:
            r=owned.report(self.args(release=True))
        self.assertEqual(r["status"],"desktop-release-shape-only")
        self.assertFalse(r["releaseTagVerified"])
        self.assertFalse(r["ownershipVerified"])
        self.assertFalse(r["iosPlayable"])
        self.assertFalse(r["desktopLaunchVerified"])
        command.assert_not_called()

    def test_wrong_release_target(self):
        self.put(self.release,"tModLoader.runtimeconfig.json",'{"runtimeOptions":{"tfm":"net10.0"}}')
        with self.assertRaises(owned.Blocked): owned.report(self.args(release=True))

    def test_malformed_runtime_object(self):
        self.put(self.release,"tModLoader.runtimeconfig.json",'{"runtimeOptions":null}')
        with self.assertRaises(owned.Blocked): owned.report(self.args(release=True))

    def test_reject_symlinked_content(self):
        (self.game/"Content/Images").rmdir()
        (self.game/"Content/Images").symlink_to(self.release,target_is_directory=True)
        with self.assertRaises(owned.Blocked): owned.report(self.args(release=True))

    def test_disjoint_roots(self):
        with self.assertRaises(owned.Blocked): owned.disjoint(self.root,self.src)

    def test_exact_versioned_files_required(self):
        (self.game/owned.VERSIONED_FILES[1]).unlink()
        with self.assertRaisesRegex(owned.Blocked,"Missing local input"):
            owned.source_inputs(self.game)

    def test_workspace_pinned_generated_shape(self):
        self.workspace()
        owned.verify_workspace(self.src,self.game,self.out)
        self.assertEqual(owned.read_workspace_values(self.workspace_xml())["BranchName"],"HEAD")
        self.assertEqual(owned.read_workspace_values(
            self.workspace_xml().replace(">HEAD<",">feature/local-baseline<"))["BranchName"],
            "feature/local-baseline")

    def test_workspace_reject_extraneous_xml_and_values(self):
        original=self.workspace_xml()
        mutations = [
            original.replace("</Project>",'<Target Name="Fixture" /></Project>'),
            original.replace("</Project>",'<Import Project="fixture.targets" /></Project>'),
            original.replace("<PropertyGroup>",'<PropertyGroup Condition="true">'),
            original.replace('ToolsVersion="14.0"', 'ToolsVersion="14.0" Condition="true"'),
            original.replace('ToolsVersion="14.0"', 'ToolsVersion="15.0"'),
            original.replace('ToolsVersion="14.0"', 'ToolsVersion="14.0" xmlns:other="urn:fixture"'),
            original.replace(owned.WORKSPACE_NS,"urn:other"),
            original.replace("<BranchName>",'<BranchName Condition="true">'),
            original.replace("<BranchName>HEAD</BranchName>",""),
            original.replace("</PropertyGroup>","<Other>fixture</Other></PropertyGroup>"),
            original.replace("</PropertyGroup>","<BranchName>HEAD</BranchName></PropertyGroup>"),
            original.replace(">HEAD<",">$(Fixture)<"),
            original.replace(">HEAD<",">&#36;(Fixture)<"),
            original.replace(">HEAD<",">%(Fixture)<"),
            original.replace(">HEAD<",">@let<"),
            original.replace(">HEAD<","><Child/>HEAD<"),
            original.replace(">HEAD<",">branch;fixture<"),
            original.replace("<PropertyGroup>","<PropertyGroup>non-whitespace"),
            original.replace("<!-- This file","<?fixture noop?> <!-- This file"),
        ]
        for text in mutations:
            with self.subTest(xml=text):
                with self.assertRaises(owned.Blocked):
                    owned.read_workspace_values(text)

    def test_all_private_report_modes_block_ci_before_reading(self):
        with patch.dict(os.environ,{"CI":"true"}), patch.object(owned,"directory") as read, patch.object(owned.subprocess,"run") as cmd:
            for args in (self.args(release=True), self.args(), self.args(build=True,confirm=True)):
                with self.assertRaisesRegex(owned.Blocked,"CI"):
                    owned.report(args)
            read.assert_not_called()
            cmd.assert_not_called()
        with patch.dict(os.environ,{"GITHUB_ACTIONS":"unexpected-value"}):
            with self.assertRaisesRegex(owned.Blocked,"CI"):
                owned.report(self.args(release=True))

    def test_workspace_reject_wrong_output(self):
        self.workspace(self.public)
        with self.assertRaisesRegex(owned.Blocked,"output"):
            owned.verify_workspace(self.src,self.game,self.out)

    def test_checkout_submodule_status(self):
        self.workspace()
        with patch.object(owned,"run_metadata",side_effect=[
                str(self.src),owned.PIN,""," "+owned.FNA_PIN+" FNA (x)\n"+" "+"a"*40+" setup/PatchReviewer (x)"]):
            owned.check_checkout(self.src)
        with patch.object(owned,"run_metadata",side_effect=[
                str(self.src),owned.PIN,"","+"+owned.FNA_PIN+" FNA (x)"]):
            with self.assertRaises(owned.Blocked): owned.check_checkout(self.src)

    def test_fna_tree_hash_is_not_gitlink_commit(self):
        self.workspace()
        self.assertEqual(owned.FNA_PIN, "2d16be6c66ffa9a157ff1bb50ffe215558b40394")
        nested_tree = "401fc6a512d2630002eebbf8692fa3419d51f847"
        with patch.object(owned,"run_metadata",side_effect=[
                str(self.src),owned.PIN,""," "+nested_tree+" FNA (x)"]):
            with self.assertRaisesRegex(owned.Blocked,"Pinned FNA submodule missing"):
                owned.check_checkout(self.src)

    def test_build_issued_only_exact_no_restore_commands(self):
        self.workspace()
        with patch.object(owned,"check_checkout"), patch.object(owned,"dotnet_sdk",return_value=("dotnet","8.0.203")), patch.object(owned,"verify_versions") as ver, patch.object(owned.subprocess,"run") as run, patch.dict(os.environ,{"CI":"false","GITHUB_ACTIONS":"false"}):
            with self.assertRaises(owned.Blocked): owned.report(self.args(build=True,confirm=False))
            run.assert_not_called()
            ver.assert_not_called()
            # Mock the trusted upstream compiler outputs. This is not proof
            # of a real binary, release identity, or an actual launch.
            def build(*a,**kw):
                if len(run.call_args_list)==3: self.fake_package(self.out)
            run.side_effect=build
            result=owned.report(self.args(build=True,confirm=True))
            self.assertEqual(result["status"],"desktop-build-completed-not-launched")
            self.assertFalse(result["iosPlayable"])
            self.assertFalse(result["ownershipVerified"])
            self.assertFalse(result["releaseTagVerified"])
            ver.assert_called_once_with("dotnet",self.game)
            self.assertEqual([c.args[0] for c in run.call_args_list], [
                 ["dotnet","build",str(self.src/rel),"-c","Release","--no-restore"] for rel in owned.PROJECTS])

    def test_build_blocked_ci_and_failure(self):
        self.workspace()
        with patch.dict(os.environ,{"GITHUB_ACTIONS":"true"}), patch.object(owned,"verify_versions") as v:
            with self.assertRaisesRegex(owned.Blocked,"CI"):
                owned.private_build(self.src,self.game,self.out,"dotnet")
            v.assert_not_called()
        with patch.dict(os.environ,{"CI":"false","GITHUB_ACTIONS":"false"}), patch.object(owned,"verify_versions"), patch.object(owned.subprocess,"run",side_effect=subprocess.CalledProcessError(1,["dotnet","build"])):
            with self.assertRaises(subprocess.CalledProcessError):
                owned.private_build(self.src,self.game,self.out,"dotnet")

if __name__=="__main__":
    unittest.main()
