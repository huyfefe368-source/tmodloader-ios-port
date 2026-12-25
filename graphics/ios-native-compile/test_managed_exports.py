import unittest
import verify_managed_exports as v


class ExportTests(unittest.TestCase):
    def setUp(self):
        self.names = sorted(v.expected() | {"vkGetInstanceProcAddr"})
        self.nm = "".join(f"0000000100000100 T _{n}\n" for n in self.names)
        self.trie = "".join(f"0x00000100  _{n}\n" for n in self.names)

    def test_matching_trie_and_globals(self):
        v.verify(self.nm, self.trie)

    def test_nm_not_enough(self):
        with self.assertRaisesRegex(ValueError, "export trie"):
            v.verify(self.nm, self.trie.replace("0x00000100", "[re-export]", 1))

    def test_undefined_not_enough(self):
        with self.assertRaisesRegex(ValueError, "nm"):
            v.verify(self.nm.replace(" T ", " U ", 1), self.trie)

    def test_reject_preintegration_baseline(self):
        with self.assertRaisesRegex(ValueError, "missing 81 symbols"):
            v.verify("0000000100109190 T _vkGetInstanceProcAddr\n", self.trie)

    def test_wrong_binding_pin(self):
        with self.assertRaisesRegex(ValueError, "Not the pinned"):
            v.binding(b"")
