import pathlib
import tempfile
import unittest
from unittest.mock import patch
import check_stack as c
import json

LOCK = json.loads(c.LOCK.read_text())
WANTED = {
  (r, p): "\n".join(x.replace(r"\s+", " ") for x in want)
  for r, p, want, _ in c.CHECKS
}

class StackAudit(unittest.TestCase):
    def test_full_pin_and_markers_is_only_source_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp).resolve()
            expected = {"": LOCK["upstream"]["commit"]}
            expected.update({x["path"]: x["commit"] for x in LOCK["gitlinks"]})
            links = {(x["parent"], x["gitlink"]): x["commit"] for x in LOCK["gitlinks"]}
            def rp(path):
                return str(path.relative_to(root)) if path != root else ""
            with patch.object(c, "head", side_effect=lambda path: expected[rp(path)]), \
                 patch.object(c, "gitlink", side_effect=lambda path, link: links[(rp(path), link)]), \
                 patch.object(c, "source_blob", side_effect=lambda path, rel: WANTED[(rp(path), rel)]):
                # macOS temporary directories can be spelled /var/... while
                # resolve() canonicalizes them to /private/var/.... Exercise
                # that case on every host with an explicit directory alias.
                with tempfile.TemporaryDirectory() as alias_dir:
                    alias = pathlib.Path(alias_dir) / "alias"
                    alias.symlink_to(root, target_is_directory=True)
                    got = c.audit(alias, LOCK)
            self.assertTrue(got["sourcePinMatches"])
            self.assertFalse(got["iosGraphicsReady"])
            self.assertFalse(got["deviceJitVerified"])
            self.assertFalse(got["gamePortReady"])
            self.assertEqual(len(got["gitlinks"]), 7)

    def test_empty_repo_and_missing_submodule_never_pass(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp).resolve()
            got = c.audit(root, LOCK)
            self.assertFalse(got["sourcePinMatches"])
            self.assertTrue(all(g["status"] == "not-initialized" for g in got["gitlinks"]))
            self.assertFalse(got["iosGraphicsReady"])

    def test_first_wrong_link_even_when_checkout_matches(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp).resolve()
            expected = {"": LOCK["upstream"]["commit"]}
            expected.update({x["path"]: x["commit"] for x in LOCK["gitlinks"]})
            links = {(x["parent"], x["gitlink"]): x["commit"] for x in LOCK["gitlinks"]}
            links[("", "FNA")] = "e"*40
            def rp(path):
                return str(path.relative_to(root)) if path != root else ""
            with patch.object(c, "head", side_effect=lambda path: expected[rp(path)]), \
                 patch.object(c, "gitlink", side_effect=lambda path, link: links[(rp(path), link)]), \
                 patch.object(c, "source_blob", side_effect=lambda path, rel: WANTED[(rp(path), rel)]):
                got = c.audit(root, LOCK)
            self.assertFalse(got["sourcePinMatches"])
            self.assertFalse(got["gitlinks"][0]["treeMatches"])

    def test_traversal_and_link_escape_rejected(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as other:
            root = pathlib.Path(tmp).resolve()
            with self.assertRaises(ValueError): c.child(root, "../outside")
            (root/"symlink").symlink_to(other, target_is_directory=True)
            with self.assertRaises(ValueError): c.child(root, "symlink")

if __name__ == "__main__":
    unittest.main()
