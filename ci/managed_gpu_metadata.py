"""Inspect the actual bundled CLI image without loading it or executing its IL.

This witnesses compiled metadata markers, not execution or a native frame.
"""
from __future__ import annotations

import struct


def stream_tables(image):
    def take(raw,pos,size):
        if min(pos,size)<0 or pos+size>len(raw):
            raise ValueError('truncated PE/CLI metadata')
        return raw[pos:pos+size]
    def u16(raw,pos):return int.from_bytes(take(raw,pos,2),'little')
    def u32(raw,pos):return int.from_bytes(take(raw,pos,4),'little')
    if take(image,0,2)!=b'MZ':raise ValueError('not PE/CLI')
    pe=u32(image,60)
    if take(image,pe,4)!=b'PE\0\0':raise ValueError('not PE/CLI')
    coff=pe+4
    count=u16(image,coff+2)
    opt=take(image,coff+20,u16(image,coff+16))
    dd={0x10b:96,0x20b:112}.get(u16(opt,0))
    if dd is None or not 0<count<=96 or u32(opt,dd-4)<15:raise ValueError('invalid PE/CLI directory')
    sections=take(image,coff+20+len(opt),count*40)
    def resolve(rva,size):
        for off in range(0,len(sections),40):
            va,rawsize,pointer=struct.unpack_from('<III',sections,off+12)
            if va<=rva and rva+size<=va+rawsize:
                return take(image,pointer+(rva-va),size)
        raise ValueError('CLI RVA outside raw sections')
    cli_rva,cli_size=struct.unpack('<II',take(opt,dd+14*8,8))
    if cli_size<72:raise ValueError('invalid CLI header')
    cli=resolve(cli_rva,72)
    meta=resolve(u32(cli,8),u32(cli,12))
    if take(meta,0,4)!=b'BSJB':raise ValueError('invalid CLI metadata signature')
    pos=(16+u32(meta,12)+3)&~3
    n=u16(meta,pos+2);pos+=4
    if not 1<=n<=32:raise ValueError('invalid CLI stream count')
    tables={}
    for _ in range(n):
        off,size=struct.unpack('<II',take(meta,pos,8));pos+=8
        end=meta.find(b'\0',pos,pos+32)
        if end<0:raise ValueError('invalid CLI stream name')
        name=meta[pos:end]
        if name in tables:raise ValueError('duplicate CLI metadata stream')
        tables[name]=take(meta,off,size)
        pos=(end+4)&~3
    return tables


def verify_gpu_markers(image,bridge_names):
    tables=stream_tables(image)
    strings=tables.get(b'#Strings',b'')
    names=sorted(set(bridge_names)|{'GpuSceneSession','FNA3D_Clear','FNA3D_SwapBuffers','FNA3D_ReadBackbuffer'})
    # #Strings permits suffix sharing. Compare complete NUL-terminated suffixes.
    if not all(n.encode('ascii')+b'\0' in strings for n in names):
        raise ValueError('missing managed render metadata marker')
    if 'TMLI MANAGED RENDER HOST'.encode('utf-16le') not in tables.get(b'#US',b''):
        raise ValueError('missing managed render host literal')
    return names
