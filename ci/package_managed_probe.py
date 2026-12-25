#!/usr/bin/env python3
"""Package our fresh device-target managed diagnostic. No signing/installation."""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import stat
import sys
import zipfile

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'graphics'/'ios-native-compile'))
from verify_ios_binary import macho


BASE='Payload/DeviceProbe.app/'
NAME='ManagedProbe-unsigned.ipa'
TOTAL_LIMIT=250_000_000
FILE_LIMIT=95_000_000
HEX64=re.compile(r'[a-f0-9]{64}\Z')
ASSEMBLY=re.compile(r'(?:DeviceProbe|TmlIos\.ManagedBoundary|Microsoft\.iOS|mscorlib|netstandard|System(?:\.[A-Za-z0-9_]+)*|Microsoft\.(?:Win32|CSharp|VisualBasic)(?:\.[A-Za-z0-9_]+)*|aot-instances)(?:\.dll|\.aotdata\.arm64)\Z')
NATIVE=re.compile(r'lib(?:System\.[A-Za-z0-9_.]+|monosgen-2\.0|mono-component-[A-Za-z0-9_-]+|xamarin-dotnet|icudata)\.dylib\Z')
README="""Original managed-runtime diagnostic for iPhone, NOT Terraria.
Unsigned iPhoneOS arm64 pre-signing archive. Use normal authorized Apple
development signing and provisioning before installation. No credentials,
provisioning profile, special entitlements, or signing service are included.
Open the app, read its managed runtime and bundled fixture results, and
share only the new test report if desired. The probe uses the supported
.NET iOS interpreter configuration for the original embedded IL fixture.
This does not test native JIT, arbitrary mods, FNA rendering or Terraria.
"""
def sha(b): return hashlib.sha256(b).hexdigest()
def read(p,limit=FILE_LIMIT):
    if p.is_symlink() or not p.is_file() or not 0 < p.stat().st_size <= limit:
        raise ValueError(f"invalid package input: {p.name}")
    return p.read_bytes()
def version(s):
    if not isinstance(s,str) or not re.fullmatch(r'[0-9]{1,3}(?:\.[0-9]{1,3}){0,2}',s):
        raise ValueError('invalid OS version')
    nums=tuple(map(int,s.split('.')))
    return nums+(0,)*(3-len(nums))
def collect_notices(directory):
    # The build first checks the anchored manifest against actual installed
    # pack licenses. Recheck every SHA and size on the exact bytes we archive.
    manifest=read(directory/'provenance.json',250_000)
    entries=json.loads(manifest)['licenses'];files={'provenance.json':manifest}
    for row in entries:
        n=row['filename']
        if n in files or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*\.txt',n):raise ValueError('invalid notice path')
        data=read(directory/n,4_000_000)
        if len(data)!=row['size'] or sha(data)!=row['sha256']:raise ValueError('notice commitment mismatch')
        files[n]=data
    if len(entries)<5 or {p.name for p in directory.iterdir()}!=set(files): raise ValueError('incomplete/extra runtime notice')
    return files

def app_files(app,fixture):
    if app.is_symlink() or app.name!='DeviceProbe.app' or not app.is_dir():
        raise ValueError('expected real DeviceProbe.app')
    files={}; inventory=[]; total=0; minimum=None
    for p in sorted(app.iterdir()):
        name=p.name
        if not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]*',name):
            raise ValueError("unsafe app member")
        # Each supported SDK product is flat for this purpose. No copying
        # directories, links, game files, profiles or unrecognized resources.
        if name in {'Info.plist','PkgInfo','runtimeconfig.bin','managed-fixture.ilbin','managed-fixture.sha256','PrivacyInfo.xcprivacy'}: mode=0o644
        elif name=='DeviceProbe' or NATIVE.fullmatch(name): mode=0o755
        elif ASSEMBLY.fullmatch(name): mode=0o644
        elif re.fullmatch(r'icudt(?:_[A-Za-z0-9]+)?\.dat',name): mode=0o644
        else: raise ValueError('unexpected managed product member: '+name)
        raw=read(p);total+=len(raw)
        if total>TOTAL_LIMIT: raise ValueError('excessive app size')
        if mode==0o755:
            info=macho(memoryview(raw),2 if name=='DeviceProbe' else 6)
            if version(info['minos'])>(18,6,2): raise ValueError('Mach-O minimum newer than target phone: '+name)
        if name=='Info.plist':
            cfg=plistlib.loads(raw);minimum=cfg.get('MinimumOSVersion')
            if (version(minimum)>(18,6,2) or cfg.get('CFBundleIdentifier')!='org.tmlios.compatprobe'
                or cfg.get('CFBundleExecutable')!='DeviceProbe' or cfg.get('CFBundleSupportedPlatforms')!=['iPhoneOS']
                or cfg.get('UIFileSharingEnabled') is not True or cfg.get('LSSupportsOpeningDocumentsInPlace') is not True):
                raise ValueError('wrong platform, minimum OS, bundle identity or report-sharing settings')
        # Release trimming can strip IL from managed assemblies; do not label
        # an assembly reference proof of execution on a physical device.
        files[BASE+name]=(raw,mode);inventory.append({'path':name,'size':len(raw),'sha256':sha(raw)})
    required={'Info.plist','DeviceProbe','managed-fixture.ilbin','managed-fixture.sha256','DeviceProbe.dll','TmlIos.ManagedBoundary.dll','Microsoft.iOS.dll','System.Private.CoreLib.dll'}
    if not all(BASE+n in files for n in required):
        raise ValueError('missing diagnostic assemblies or fixture')
    value=files[BASE+'managed-fixture.ilbin'][0]; recorded=files[BASE+'managed-fixture.sha256'][0].decode('ascii').strip()
    if value!=read(fixture,1_000_000) or not HEX64.fullmatch(recorded) or sha(value)!=recorded:
        raise ValueError('bundled IL fixture hash/bytes do not match the separately built original')
    return files,inventory,minimum,recorded

def write_zip(path,files):
    with zipfile.ZipFile(path,'x',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
        for n,(data,mode) in sorted(files.items()):
            zi=zipfile.ZipInfo(n,(1980,1,1,0,0,0));zi.create_system=3
            zi.external_attr=(stat.S_IFREG|mode)<<16;zi.compress_type=zipfile.ZIP_DEFLATED
            z.writestr(zi,data)
    with zipfile.ZipFile(path) as z:
        if z.testzip() is not None or len(z.namelist())!=len(files) or set(z.namelist())!=set(files):
            raise ValueError('invalid IPA member inventory')
        for n,(data,mode) in files.items():
            zi=z.getinfo(n)
            if zi.external_attr>>16 != stat.S_IFREG|mode or z.read(n)!=data:
                raise ValueError('archive verification failed')
def package(app,fixture,commit,out,notice_dir):
    if not re.fullmatch(r'[0-9a-f]{40}',commit):raise ValueError('invalid source revision')
    if not out.is_absolute() or out.resolve().is_relative_to(ROOT) or out.exists():
        raise ValueError('expected fresh external output directory')
    files,inventory,minimum,fixture_hash=app_files(app,fixture)
    notices=collect_notices(notice_dir)
    for n,data in notices.items():
        if not re.fullmatch(r'[A-Za-z0-9_.-]+',n) or not isinstance(data,bytes) or not data: raise ValueError('invalid notice')
        files[BASE+'ThirdPartyNotices/'+n]=(data,0o644)
    toolchain=json.loads(notices['provenance.json'])
    if (toolchain.get('sdk'),toolchain.get('workloadSet'))!=('10.0.302','10.0.302.0'):
        raise ValueError('managed package and audited licenses use different toolchains')
    report={'sourceCommit':commit,'sdk':toolchain['sdk'],'workloadSet':toolchain['workloadSet'],'runtimeIdentifier':'ios-arm64','minimumOS':minimum,
            'fixtureSHA256':fixture_hash,'appInputs':inventory,'noticeSHA256':{n:sha(d) for n,d in notices.items()},
            'requiresDevelopmentSigning':True,'nativeJitVerified':False,'gameReady':False,'physicalDeviceRunVerified':False}
    files[BASE+'ThirdPartyNotices/BUILD-PROVENANCE.json']=((json.dumps(report,indent=2,sort_keys=True)+'\n').encode(),0o644)
    out.mkdir(parents=True)
    write_zip(out/NAME,files)
    digest=sha(read(out/NAME,TOTAL_LIMIT))
    (out/'SHA256SUMS.txt').write_text(f'{digest}  {NAME}\n',encoding='ascii')
    (out/'README.txt').write_text(README,encoding='utf-8')
    return {'artifact':NAME,'sha256':digest,'appMembers':len(inventory),'archiveMembers':len(files),'fixtureSHA256':fixture_hash,
            'requiresDevelopmentSigning':True,'nativeJitVerified':False,'gameReady':False,'physicalDeviceRunVerified':False}
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--app',type=Path,required=True);p.add_argument('--fixture',type=Path,required=True)
    p.add_argument('--commit',required=True);p.add_argument('--out',type=Path,required=True);p.add_argument('--notice-dir',type=Path,required=True);a=p.parse_args()
    print(json.dumps(package(a.app,a.fixture,a.commit,a.out,a.notice_dir),sort_keys=True))
