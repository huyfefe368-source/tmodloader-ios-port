"""Verify *native* export availability for the exact managed FNA graphics binding."""
import argparse
import hashlib
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE_SHA256 = "60765ec59a74d4a45f036fe0043ca1248da681a93dc44b921a1f36c59052144a"
LIST_SHA256 = "5a87e3ba121527832387bf9ea4b1fd8026a1fbc0b7d638f2cf0a0aaacdd95055"
ATTR = r"\[DllImport\(nativeLibName, CallingConvention = CallingConvention.Cdecl\)\]"
DECL = ATTR + r"\s+(?:private|public) static extern (?:unsafe )?[\w.]+\s+(FNA3D_\w+)\s*\("


def expected():
    raw = (HERE / "fna-managed-exports.txt").read_bytes()
    if hashlib.sha256(raw).hexdigest() != LIST_SHA256:
        raise ValueError("Changed pinned FNA export list")
    names = raw.decode("ascii").splitlines()
    if len(set(names)) != 81 or names != sorted(set(names)) or not all(
        re.fullmatch(r"FNA3D_[A-Za-z0-9_]+", n) for n in names
    ):
        raise ValueError("Malformed managed FNA export list")
    return set(names)


def binding(raw):
    if hashlib.sha256(raw).hexdigest() != SOURCE_SHA256:
        raise ValueError("Not the pinned FNA3D.cs")
    source = raw.decode("utf-8-sig")
    names = re.findall(DECL, source)
    if (len(re.findall(ATTR, source)), len(names), set(names)) != (85, 85, expected()):
        raise ValueError("Managed/native source contract differs")


def verify(nm, trie):
    required = expected() | {"vkGetInstanceProcAddr"}
    # Only globally defined text symbols, not unresolved imports or data.
    found = set(re.findall(r"(?m)^\s*[0-9a-fA-F]+\s+T\s+_(\w+)\s*$", nm))
    # llvm-objdump --macho --exports-trie: require a local exported address,
    # not a re-export, weak resolver, or symbol mentioned in another line.
    exported = set(re.findall(r"(?m)^\s*0x[0-9a-fA-F]+\s+_(\w+)\s*$", trie))
    for kind, names in (("nm", found), ("export trie", exported)):
        missing = sorted(required - names)
        if missing:
            raise ValueError(f"{kind}: missing {len(missing)} symbols including {missing[0]}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binding", type=Path, help="Optional exact original public FNA3D.cs")
    p.add_argument("--nm", type=Path, help="xcrun nm -gU DEVICE_EXECUTABLE output")
    p.add_argument("--trie", type=Path, help="xcrun llvm-objdump --macho --exports-trie output")
    args = p.parse_args()
    if bool(args.nm) != bool(args.trie) or not (args.binding or args.nm):
        p.error("Supply --nm and --trie together, or --binding")
    if args.binding:
        binding(args.binding.read_bytes())
        print("Pinned managed graphics binding: 85 declarations map to 81 distinct FNA3D exports.")
    if args.nm:
        verify(args.nm.read_text(), args.trie.read_text())
        print("Native binary: all 81 renderer P/Invoke names + Vulkan loader publicly exported. Managed execution not tested.")


if __name__ == "__main__":
    main()
