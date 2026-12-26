"""Verify actual chosen translation units, scene adapter, compile definitions and their bytes."""
import hashlib
import json
from pathlib import Path
import shlex
import sys


def verify(root, work, commands):
    ui = work / 'deps/SDL2/src/video/uikit'
    host = root / 'graphics/managed-frame-followon/WindowHost.c'
    units = {
        host: ('tmli_managed_fna_framework', ()),
        work/'deps/FNA3D/src/FNA3D_Driver_Vulkan.c': ('tmli_legacy_fna3d', ('FNA3D_DRIVER_VULKAN',)),
    }
    for n in ('SDL_uikitwindow.m','SDL_uikitappdelegate.m','SDL_uikitvulkan.m'):
        units[ui/n] = ('SDL2-static', ('TMLI_SDL2_SINGLE_SCENE=1','TMLI_SDL2_MANAGED_SCENE=1'))
    # Multiple CMake targets can compile the same source. Require the right
    # target object, not a coincidental command for another executable.
    for path, (target,defines) in units.items():
        matching = []
        for c in commands:
            cwd = Path(c['directory'])
            if (cwd/c['file']).resolve()!=path.resolve(): continue
            argv = c.get('arguments') or shlex.split(c['command'])
            if '-o' not in argv or not argv[argv.index('-o')+1].endswith('.o'): continue
            if 'CMakeFiles/'+target+'.dir/' not in argv[argv.index('-o')+1]: continue
            matching.append(argv)
        if len(matching)!=1 or not all('-D'+d in matching[0] for d in defines):
            raise ValueError('missing expected compile contract for '+path.name)
    adapter = ui/'SDL_uikit_managed_scene.inc'
    if (adapter.read_bytes() != (root/'graphics/ios-scene-adapter'/adapter.name).read_bytes() or
        '#import "SDL_uikit_managed_scene.inc"' not in (ui/'SDL_uikitappdelegate.m').read_text() or
        '[[SDL_uikitwindow alloc] initWithWindowScene:scene]' not in (ui/'SDL_uikitwindow.m').read_text()):
        raise ValueError('SDL build did not consume the external real UIWindowScene bridge')
    files = [*units.keys(), adapter, ui/'SDL_uikit_managed_phase.h']
    return {'managedGpuBuild':True, 'sceneAdapterApplied':True,
            'deviceRunProven':False,
            'sourceSHA256':{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in files}}


if __name__ == '__main__':
    root,work = (Path(p).resolve() for p in sys.argv[1:])
    print(json.dumps(verify(root,work,json.loads((work/'build/compile_commands.json').read_text())),sort_keys=True))
