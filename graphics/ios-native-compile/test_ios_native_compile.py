import io
import pathlib
import struct
import tarfile
import tempfile
import unittest

import prepare_ios_deps as prep
import verify_ios_binary as v

def obj(platform=2,cpu=v.CPU_ARM64,kind=v.MH_OBJECT,minos=15<<16):
    return (struct.pack("<8I",0xFEEDFACF,cpu,0,kind,1,24,0,0) +
            struct.pack("<6I",v.LC_BUILD_VERSION,24,platform,minos,(27<<16)|(2<<8),0))

def member(name,body):
    header=(f"{name:<16}{'0':<12}{'0':<6}{'0':<6}{'100644':<8}{len(body):<10}\x60\n").encode()
    assert len(header)==60
    return header+body+(b"\n" if len(body)%2 else b"")

def ar(*members):
    return b"!<arch>\n"+b"".join(members)

class BinaryTests(unittest.TestCase):
    def test_device_object_and_executable(self):
        self.assertEqual(v.macho(memoryview(obj()),v.MH_OBJECT)["platform"],"ios-device")
        self.assertEqual(v.macho(memoryview(obj(kind=v.MH_EXECUTE)),v.MH_EXECUTE)["sdk"],"27.2.0")

    def test_reject_simulator_and_mac(self):
        for platform in [1,7]:
            with self.assertRaises(ValueError): v.macho(memoryview(obj(platform=platform)),v.MH_OBJECT)

    def test_reject_other_cpu_missing_truncated(self):
        for raw in [obj(cpu=0x01000007),obj()[:-1],b"",obj(kind=v.MH_EXECUTE)]:
            with self.assertRaises(ValueError): v.macho(memoryview(raw),v.MH_OBJECT)

    def test_archive_mixed_platform_fails(self):
        good=member("good.o/",obj())
        bad=member("bad.o/",obj(platform=7))
        self.assertEqual(len(v.archive(memoryview(ar(good)))),1)
        with self.assertRaises(ValueError): v.archive(memoryview(ar(good,bad)))

    def test_bsd_extended_name_symdef_and_wrong_sha(self):
        sym=member("__.SYMDEF/",b"x")
        name=b"long-object-name.o\0"
        bsd=member("#1/"+str(len(name)),name+obj())
        self.assertEqual(v.archive(memoryview(ar(sym,bsd)))[0]["member"],"long-object-name.o")
        with tempfile.TemporaryDirectory() as t:
            p=pathlib.Path(t)/"a.a";p.write_bytes(ar(sym,bsd))
            with self.assertRaises(ValueError):v.inspect(p,"archive","0"*64,15<<16)
            with self.assertRaises(ValueError):v.inspect(p,"archive",None,14<<16)
            self.assertFalse(v.inspect(p,"archive",None,15<<16)["gameReady"])

class ExtractionTests(unittest.TestCase):
    def test_unsafe_paths(self):
        for name in ["../x","/tmp/x","root/../../x","root\\x"]:
            with self.assertRaises(ValueError):prep.safe_relative(name)

    def test_reject_unexpected_symbolic_link(self):
        with tempfile.TemporaryDirectory() as t:
            root=pathlib.Path(t);p=root/"a.tar"
            with tarfile.open(p,"w") as tar:
                ti=tarfile.TarInfo("prefix/link");ti.type=tarfile.SYMTYPE;ti.linkname="../escape"
                tar.addfile(ti)
            with self.assertRaises(ValueError):prep.extract_source(p,root/"dest","fna3d")

    def test_extract_regular_file_and_digest(self):
        import hashlib
        with tempfile.TemporaryDirectory() as t:
            root=pathlib.Path(t);p=root/"a.tar";body=b"original source"
            with tarfile.open(p,"w") as tar:
                ti=tarfile.TarInfo("prefix/source.txt");ti.size=len(body)
                tar.addfile(ti,io.BytesIO(body))
            h=hashlib.sha256(p.read_bytes()).hexdigest()
            prep.validate_file(p,p.stat().st_size,h)
            self.assertEqual(prep.extract_source(p,root/"dest","fna3d"),1)
            self.assertEqual((root/"dest/source.txt").read_bytes(),body)
            with self.assertRaises(ValueError):prep.validate_file(p,p.stat().st_size,"0"*64)

if __name__=="__main__":
    unittest.main()
