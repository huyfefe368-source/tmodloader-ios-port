"""Post-link metadata audit; no executable is loaded by this script."""
import hashlib
import json
from pathlib import Path
import plistlib
import re
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from verify_ios_binary import macho

name = '@rpath/FNA3D.framework/FNA3D'


def inspect(fw, install, libs, nm):
    if fw.name != 'FNA3D.framework' or fw.is_symlink():
        raise ValueError('unexpected bundle')
    members = list(fw.iterdir())
    if ({p.name for p in members} != {'FNA3D', 'Info.plist'} or
        any(p.is_symlink() or not p.is_file() for p in members)):
        raise ValueError('unexpected or nonregular bundle member')
    if not 32 < (fw/'FNA3D').stat().st_size <= 96*1024*1024:
        raise ValueError('unexpected native image size')
    raw = (fw/'FNA3D').read_bytes()
    img = macho(memoryview(raw), 6)  # MH_DYLIB, thin physical ARM64 iPhoneOS
    if img['minos'] != '15.0.0' or img['sdk'] != '26.5.0':
        raise ValueError('incorrect deployment SDK/minimum')
    settings = plistlib.loads((fw/'Info.plist').read_bytes())
    for k,v in {'CFBundlePackageType':'FMWK','CFBundleExecutable':'FNA3D',
                'CFBundleIdentifier':'org.tmli.lab.fna3d.framework',
                'MinimumOSVersion':'15.0','CFBundleSupportedPlatforms':['iPhoneOS']}.items():
        if settings.get(k) != v: raise ValueError('unexpected '+k)
    if [x.strip() for x in install.splitlines()[1:]] != [name]:
        raise ValueError('incorrect LC_ID_DYLIB')
    linked = [x.strip().split(' (compatibility version',1)[0] for x in libs.splitlines()[1:]]
    if len(linked) < 2 or linked[0] != name or any(not n.startswith(('/System/Library/Frameworks/', '/usr/lib/')) for n in linked[1:]):
        raise ValueError('unexpected non-system load command')
    if re.search(r'\s_(main|SDL_main)\s*$', nm,re.M): raise ValueError('unexpected app entry point')
    return {'bundleId':settings['CFBundleIdentifier'], 'installName':name, 'platform':img['platform'],
            'arch':img['arch'], 'minOS':img['minos'], 'sdk':img['sdk'],
            'frameworkSHA256':hashlib.sha256(raw).hexdigest(), 'sizeBytes':len(raw),
            'deviceExecutionVerified':False, 'jitVerified':False, 'gameReady':False}


def audit_bridge(nm, trie, mode):
    if mode not in ('0','1'): raise ValueError('Unknown managed GPU mode')
    source = Path(__file__).with_name('gpu-exports.txt').read_text().splitlines()
    required = {'TMLI_Frame' + x for x in ('Create','Ready','Drawable','Destroy','LastError')} | {
                'TMLI_ManagedScene' + x for x in ('Attach','Phase','Geometry','Detach')}
    if sorted(required) != source: raise ValueError('Changed GPU bridge contract')
    wanted = required if mode=='1' else set()
    for label, output, pattern in (
        ('nm',nm,r'^\s*([a-fA-F0-9]+)\s+T\s+_(TMLI_\w+)\s*$'),
        ('dyld',trie,r'^\s*0x([a-fA-F0-9]+)\s+_(TMLI_\w+)\s*$')):
        # Reject lab-symbol reexports, weak stubs, duplicate definitions and
        # null addresses, not just absent symbol names. Ordinary FNA3D and
        # Vulkan exports are independently checked by verify_managed_exports.
        lines = [line for line in output.splitlines() if re.search(r'(?<!\w)_TMLI_\w+',line)]
        matches = [re.fullmatch(pattern,line) for line in lines]
        if (len(matches)!=len(wanted) or not all(matches)
            or {m[2] for m in matches}!=wanted
            or any(int(m[1],16)==0 for m in matches)):
            raise ValueError(label+': wrong managed GPU bridge definitions')
    return {'managedGpuBuild': mode=='1', 'gpuBridgeVerifiedExports': sorted(wanted),
            'gpuBridgeVerifiedExportCount':len(wanted)}


if __name__ == '__main__':
    fw, install, libs, nm, trie = map(Path, sys.argv[1:6])
    info = inspect(fw, install.read_text(), libs.read_text(), nm.read_text())
    info.update(audit_bridge(nm.read_text(), trie.read_text(), sys.argv[6]))
    print(json.dumps(info, sort_keys=True))
