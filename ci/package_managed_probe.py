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
import struct
import sys
import zipfile

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'graphics'/'ios-native-compile'))
from verify_ios_binary import macho
from managed_gpu_metadata import verify_gpu_markers


BASE='Payload/DeviceProbe.app/'
NAME='ManagedProbe-unsigned.ipa'
FNA_NAME='ManagedFnaProbe-unsigned.ipa'
GPU_NAME='ManagedGpuIntegration-unsigned.ipa'
GPU_EXPORTS={*(f'TMLI_Frame{n}' for n in ('Create','Ready','Drawable','Destroy','LastError')),
             *(f'TMLI_ManagedScene{n}' for n in ('Attach','Phase','Geometry','Detach'))}
GPU_README="""Internal managed graphics integration build; not Terraria or a playable launcher.
The iPhoneOS arm64 app was cross-compiled with the supported .NET interpreter
and a version of SDL2 modified for the managed UIKit scene. The FNA3D framework
was checked after embedding. A compiled export is not evidence of drawing a
frame on a physical phone. No native JIT, game, mods or signing are provided.
This is engineering output, not a request for another standalone device test.
"""
FW='FNA3D.framework'
FRAMEWORK_INSTALL_NAME='@rpath/FNA3D.framework/FNA3D'
MANAGED_NOTICE_SHA='0a5656dfeaffe35ef75ce4d80c65e9cf59528cb79e544a0b6f54ccb67e22ec82'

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

def load_strings(data, command, minimum):
    # Only call after macho() verifies every load command's outer bounds.
    result=[]
    pos=32
    for _ in range(struct.unpack_from('<I',data,16)[0]):
        cmd,size=struct.unpack_from('<II',data,pos)
        if cmd==command:
            if size<minimum:raise ValueError('short string command')
            off=struct.unpack_from('<I',data,pos+8)[0]
            if not minimum<=off<size:raise ValueError('bad Mach-O string offset')
            cstr=data[pos+off:pos+size]
            if b'\x00' not in cstr:raise ValueError('unterminated Mach-O string')
            result.append(cstr.split(b'\x00',1)[0].decode('utf-8'))
        pos+=size
    return result

def framework_members(directory,source):
    if directory.is_symlink() or not directory.is_dir() or {p.name for p in directory.iterdir()}!={FW}:
        raise ValueError('expected exactly one audited embedded framework')
    embedded=directory/FW
    for fw in [embedded,source]:
        if fw.name!=FW or fw.is_symlink() or not fw.is_dir() or {p.name for p in fw.iterdir()}!={'FNA3D','Info.plist'}:
            raise ValueError('unexpected framework contents')
    raw=read(embedded/'FNA3D');built=read(source/'FNA3D')
    if raw!=built:raise ValueError('embedded and freshly built FNA3D binary differ')
    info=macho(memoryview(raw),6)
    if version(info['minos'])>(18,6,2):raise ValueError('wrong framework minimum')
    if load_strings(raw,0xd,24)!=[FRAMEWORK_INSTALL_NAME]:raise ValueError('wrong framework install name')
    iraw=read(embedded/'Info.plist')
    for cfg in [plistlib.loads(iraw),plistlib.loads(read(source/'Info.plist'))]:
        if (cfg.get('CFBundleIdentifier'),cfg.get('CFBundlePackageType'),cfg.get('CFBundleExecutable'))!=('org.tmli.lab.fna3d.framework','FMWK','FNA3D'):
            raise ValueError('invalid FNA3D framework identity')
    prefix='Frameworks/'+FW+'/'
    return {prefix+'FNA3D':(raw,0o755),prefix+'Info.plist':(iraw,0o644)}

def app_files(app,fixture,framework=None):
    if app.is_symlink() or app.name!='DeviceProbe.app' or not app.is_dir():
        raise ValueError('expected real DeviceProbe.app')
    files={}; inventory=[]; total=0; minimum=None
    for p in sorted(app.iterdir()):
        name=p.name
        if name=='Frameworks' and framework is not None:
            for rel,(raw,mode) in framework_members(p,framework).items():
                total+=len(raw)
                if total>TOTAL_LIMIT:raise ValueError('excessive app size')
                files[BASE+rel]=(raw,mode)
                inventory.append({'path':rel,'size':len(raw),'sha256':sha(raw)})
            continue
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
    if framework is not None:
        if BASE+'Frameworks/'+FW+'/FNA3D' not in files:raise ValueError('missing embedded FNA3D')
        paths=set(load_strings(files[BASE+'DeviceProbe'][0],0x8000001c,12))
        if not paths.intersection({'@executable_path/Frameworks','@loader_path/Frameworks'}):
            raise ValueError('no app framework runpath')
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
def gpu_evidence(directory,embedded):
    raw=read(directory/'framework.json',100_000)
    audit=json.loads(raw)
    if (audit.get('managedGpuBuild') is not True
        or audit.get('gpuBridgeVerifiedExportCount')!=len(GPU_EXPORTS)
        or audit.get('gpuBridgeVerifiedExports')!=sorted(GPU_EXPORTS)
        or audit.get('frameworkSHA256')!=sha(embedded)
        or audit.get('deviceExecutionVerified') is not False):
        raise ValueError('embedded GPU framework evidence does not match image and mode')
    hashes={'framework.json':sha(raw)}
    sources_raw=read(directory/'gpu-source-provenance.json',100_000)
    sources=json.loads(sources_raw)
    checked=sources.get('sourceSHA256',{})
    required={'WindowHost.c','FNA3D_Driver_Vulkan.c','SDL_uikitwindow.m','SDL_uikitappdelegate.m',
              'SDL_uikitvulkan.m','SDL_uikit_managed_scene.inc','SDL_uikit_managed_phase.h'}
    if (sources.get('managedGpuBuild') is not True or sources.get('sceneAdapterApplied') is not True
        or sources.get('deviceRunProven') is not False or not isinstance(checked,dict)
        or set(checked)!=required or not all(isinstance(d,str) and HEX64.fullmatch(d) for d in checked.values())):
        raise ValueError('modified SDL2/renderer build input evidence missing')
    hashes['gpu-source-provenance.json']=sha(sources_raw)
    for filename,pattern in [
        ('framework-nm.txt',r'^\s*([a-fA-F0-9]+)\s+T\s+_(\w+)\s*$'),
        ('framework-exports.txt',r'^\s*0x([a-fA-F0-9]+)\s+_(\w+)\s*$')]:
        raw=read(directory/filename,8_000_000)
        hashes[filename]=sha(raw)
        hits=[name for line in raw.decode('utf-8').splitlines()
              if (m:=re.fullmatch(pattern,line)) and int(m[1],16)>0
              and (name:=m[2]) in GPU_EXPORTS]
        if sorted(hits)!=sorted(GPU_EXPORTS):
            raise ValueError('missing or ambiguous local GPU export: '+filename)
    return {'verifiedLocalGpuExports':sorted(GPU_EXPORTS),'embeddedVerificationSHA256':hashes,
            'verifiedNativeBuildInputSHA256':checked}

def package(app,fixture,commit,out,notice_dir,*,framework=None,native_deps=None,managed_gpu=False,embedded_gpu_evidence=None):
    if not re.fullmatch(r'[0-9a-f]{40}',commit):raise ValueError('invalid source revision')
    if not out.is_absolute() or out.resolve().is_relative_to(ROOT) or out.exists():
        raise ValueError('expected fresh external output directory')
    bridge=framework is not None
    if bridge!=(native_deps is not None):raise ValueError('framework/dependency pair required')
    if managed_gpu != (embedded_gpu_evidence is not None) or (managed_gpu and not bridge):
        raise ValueError('managed GPU requires embedded framework and verifier evidence')
    files,inventory,minimum,fixture_hash=app_files(app,fixture,framework)
    package_name=GPU_NAME if managed_gpu else FNA_NAME if bridge else NAME
    managed_prefix='ThirdPartyNotices/Managed/' if bridge else 'ThirdPartyNotices/'
    notices=collect_notices(notice_dir)
    for n,data in notices.items():
        if not re.fullmatch(r'[A-Za-z0-9_.-]+',n) or not isinstance(data,bytes) or not data: raise ValueError('invalid notice')
        files[BASE+managed_prefix+n]=(data,0o644)
    toolchain=json.loads(notices['provenance.json'])
    if (toolchain.get('sdk'),toolchain.get('workloadSet'))!=('10.0.302','10.0.302.0'):
        raise ValueError('managed package and audited licenses use different toolchains')
    report={'sourceCommit':commit,'sdk':toolchain['sdk'],'workloadSet':toolchain['workloadSet'],'runtimeIdentifier':'ios-arm64','minimumOS':minimum,
            'fixtureSHA256':fixture_hash,'appInputs':inventory,'noticeSHA256':{n:sha(d) for n,d in notices.items()},
            'requiresDevelopmentSigning':True,'nativeJitVerified':False,'gameReady':False,'physicalDeviceRunVerified':False}
    if bridge:
        from package_rgb_probe import notices as verified_native_notices
        if len(notices)!=6 or sha(notices['provenance.json'])!=MANAGED_NOTICE_SHA:raise ValueError('wrong managed inventory')
        native,_,manifest_raw=verified_native_notices(native_deps,ROOT)
        lock=read(ROOT/'graphics/ios-native-compile/ios-native-deps.lock.json')
        for n,raw in {**native,'REFERENCE-NOTICE-INVENTORY.json':manifest_raw}.items():
            files[BASE+'ThirdPartyNotices/Native/'+n]=(raw,0o644)
        embedded=files[BASE+'Frameworks/'+FW+'/FNA3D'][0]
        report.update(nativeFramework='Frameworks/FNA3D.framework/FNA3D',
            freshlyBuiltFrameworkSHA256=sha(read(framework/'FNA3D')),embeddedFrameworkSHA256=sha(embedded),
            nativeDependencyPins=json.loads(lock)['assets'],nativeLockSHA256=sha(lock),
            nativeNoticeManifestSHA256=sha(manifest_raw),managedNoticeManifestSHA256=MANAGED_NOTICE_SHA,
            nativeNoticeSHA256={n:sha(raw) for n,raw in native.items()},totalLicenseTexts=len(native)+len(notices)-1,
            sdl2SceneAdapterApplied=managed_gpu,managedGpuBuild=managed_gpu,
            managedFnaDeviceVerified=False,managedGpuFrameOnDeviceVerified=False,
            noticeScope=('Native and Managed reference manifests are historical constituent notice inventories. '
                + ('This combined app embeds FNA3D.framework with pinned SDL2-static MODIFIED for an external, managed UIKit scene. It does not link SDL2main.'
                   if managed_gpu else 'This combined app embeds FNA3D.framework, linked with pristine pinned SDL2-static, no SDL2main or RGB scene patch.')))
        if managed_gpu:
            report.update(gpu_evidence(embedded_gpu_evidence,embedded))
            managed=files[BASE+'DeviceProbe.dll'][0]
            report.update(compiledManagedAssemblySHA256=sha(managed),
                          compiledManagedMetadataMarkers=verify_gpu_markers(managed,GPU_EXPORTS))
    files[BASE+'ThirdPartyNotices/BUILD-PROVENANCE.json']=((json.dumps(report,indent=2,sort_keys=True)+'\n').encode(),0o644)
    out.mkdir(parents=True)
    write_zip(out/package_name,files)
    digest=sha(read(out/package_name,TOTAL_LIMIT))
    (out/'SHA256SUMS.txt').write_text(f'{digest}  {package_name}\n',encoding='ascii')
    (out/'README.txt').write_text(GPU_README if managed_gpu else README + ('\nThis build also calls FNA3D in the same .NET process and validates native image callbacks and RGBA data. It does not test a managed GPU frame. Valid development signing must include the embedded framework.\n' if bridge else ''),encoding='utf-8')
    return {'artifact':package_name,'fnaFrameworkPackaged':bridge,'managedGpuIntegrationPackaged':managed_gpu,'managedGpuFrameOnDeviceVerified':False,'sha256':digest,'appMembers':len(inventory),'archiveMembers':len(files),'fixtureSHA256':fixture_hash,
            'requiresDevelopmentSigning':True,'nativeJitVerified':False,'gameReady':False,'physicalDeviceRunVerified':False}
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--app',type=Path,required=True);p.add_argument('--fixture',type=Path,required=True)
    p.add_argument('--commit',required=True);p.add_argument('--out',type=Path,required=True);p.add_argument('--notice-dir',type=Path,required=True);p.add_argument('--framework',type=Path);p.add_argument('--native-deps',type=Path)
    p.add_argument('--managed-gpu',action='store_true');p.add_argument('--embedded-gpu-evidence',type=Path);a=p.parse_args()
    print(json.dumps(package(a.app,a.fixture,a.commit,a.out,a.notice_dir,framework=a.framework,native_deps=a.native_deps,managed_gpu=a.managed_gpu,embedded_gpu_evidence=a.embedded_gpu_evidence),sort_keys=True))
