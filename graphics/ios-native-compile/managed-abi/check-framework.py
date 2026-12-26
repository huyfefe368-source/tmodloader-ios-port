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


if __name__ == '__main__':
    fw, install, libs, nm = map(Path, sys.argv[1:])
    print(json.dumps(inspect(fw, install.read_text(), libs.read_text(), nm.read_text()), sort_keys=True))
