"""Synthetic PE/CLI stream layouts for packaging tests; no assembly executes."""
import struct
import unittest
import managed_gpu_metadata as m
from package_managed_probe import GPU_EXPORTS


def gpu_image(*,use_marker=True,extra=()):
    names=[*sorted(GPU_EXPORTS),'GpuSceneSession','FNA3D_Clear','FNA3D_SwapBuffers','FNA3D_ReadBackbuffer',*extra]
    strings=b'\0'+b'\0'.join(n.encode() for n in names)+b'\0'
    user=('TMLI MANAGED RENDER HOST' if use_marker else 'NOT GPU').encode('utf-16le')
    tables=[(b'#Strings',strings),(b'#US',user)]
    meta=bytearray(b'BSJB'+bytes(8)+struct.pack('<I',4)+b'v4\0\0'+struct.pack('<HH',0,len(tables)))
    headers_size=sum(8+(len(n)+4)//4*4 for n,_ in tables)
    data=bytearray()
    total=len(meta)+headers_size
    for name,blob in tables:
        meta+=struct.pack('<II',total+len(data),len(blob))+name+b'\0'
        meta+=bytes(-len(meta)%4);data+=blob
    meta+=data
    image=bytearray(512+72+len(meta))
    image[:2]=b'MZ'; struct.pack_into('<I',image,60,128);image[128:132]=b'PE\0\0'
    struct.pack_into('<H',image,134,1);struct.pack_into('<H',image,148,224)
    struct.pack_into('<H',image,152,0x10b);struct.pack_into('<I',image,152+92,16)
    struct.pack_into('<II',image,152+96+14*8,0x2000,72)
    struct.pack_into('<III',image,152+224+12,0x2000,len(image)-512,512)
    struct.pack_into('<III',image,512+4,0,0x2000+72,len(meta))
    image[584:]=meta
    return bytes(image)


class MetadataTests(unittest.TestCase):
    def test_streams_and_compiled_markers(self):
        names=m.verify_gpu_markers(gpu_image(),GPU_EXPORTS)
        self.assertEqual(len(names),13)
    def test_not_raw_substring_search(self):
        # String appended to file outside the CLI heap must NOT enable the flag.
        with self.assertRaisesRegex(ValueError,'literal'):
            m.verify_gpu_markers(gpu_image(use_marker=False)+'TMLI MANAGED RENDER HOST'.encode('utf-16le'),GPU_EXPORTS)
        with self.assertRaisesRegex(ValueError,'metadata marker'):
            m.verify_gpu_markers(gpu_image()+b'AbsentMarker\x00',{'AbsentMarker'})
    def test_truncation_fails_closed(self):
        image=gpu_image()
        for cut in (0,63,129,319,512,582,len(image)-1):
            with self.subTest(cut=cut),self.assertRaises(ValueError):m.verify_gpu_markers(image[:cut],GPU_EXPORTS)
