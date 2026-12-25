import importlib.util
import pathlib
import subprocess
import tempfile
import unittest
spec = importlib.util.spec_from_file_location("check_upstream", pathlib.Path(__file__).parents[1] / "tools" / "check_upstream.py")
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)

class SourceAuditTest(unittest.TestCase):
    def test_local_fixture_pinned_commit_and_markers(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=pathlib.Path(tmp)
            subprocess.run(["git","init","-q",str(root)],check=True)
            for _, name, markers in audit.CHECKS:
                d=root/name; d.parent.mkdir(parents=True, exist_ok=True); d.write_text("\n".join(markers))
            subprocess.run(["git","-C",str(root),"add","."],check=True)
            subprocess.run(["git","-C",str(root),"-c","user.name=Fixture","-c","user.email=fixture@example.invalid","commit","-qm","Fixture"],check=True)
            actual=audit.git_head(root)
            result=audit.audit(root,actual)
            self.assertTrue(result["sourceCommitMatchesPin"])
            self.assertFalse(result["gamePortReady"])
            self.assertEqual(result["physicalDeviceJit"],"unverified")
            self.assertTrue(all(x["status"]=="marker-present" for x in result["checks"]))
            self.assertFalse(audit.audit(root,"0"*40)["sourceCommitMatchesPin"])

if __name__=="__main__": unittest.main()
