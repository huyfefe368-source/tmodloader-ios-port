"""The host can test fail-closed GPU-variant gates. No Apple/physical execution implied."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

HERE = Path(__file__).resolve().parent / 'managed-abi'


def module(name):
    spec=importlib.util.spec_from_file_location(name,HERE/(name+'.py'))
    mod=importlib.util.module_from_spec(spec); spec.loader.exec_module(mod); return mod


class GPUBridge(unittest.TestCase):
    def setUp(self):
        self.bridge=module('check-framework')
        self.names=(HERE/'gpu-exports.txt').read_text().splitlines()
        self.nm='\n'.join(f'0000{n+1:x} T _{s}' for n,s in enumerate(self.names))
        self.trie='\n'.join(f'0x{n+1:x} _{s}' for n,s in enumerate(self.names))

    def test_real_positive_addresses(self):
        self.assertEqual(self.bridge.audit_bridge(self.nm,self.trie,'1')['gpuBridgeVerifiedExports'], self.names)

    def test_absence_and_baseline(self):
        self.assertFalse(self.bridge.audit_bridge('', '', '0')['managedGpuBuild'])
        for a,b,mode in [(self.nm,self.trie,'0'),('',self.trie,'1'),(self.nm,'','1'),('','','true')]:
            with self.assertRaises(ValueError): self.bridge.audit_bridge(a,b,mode)

    def test_reject_null_import_reexport_duplicate(self):
        malformed = [(self.nm.replace('00001 T','00000 T'),self.trie),
                     (self.nm.replace('00001 T','00001 U'),self.trie),
                     (self.nm,self.trie.replace('0x1 ','0x0 ')),
                     (self.nm,self.trie.replace('0x1 ',' [re-export] ')),
                     (self.nm+'\n'+self.nm.splitlines()[0],self.trie),
                     (self.nm,self.trie+'\n0x5432 _TMLI_Invented')]
        for a,b in malformed:
            with self.assertRaises(ValueError): self.bridge.audit_bridge(a,b,'1')


class CompileContracts(unittest.TestCase):
    def setUp(self):
        self.verify=module('check-gpu-inputs').verify
        tmp=tempfile.TemporaryDirectory();self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name)/'source';self.work=Path(tmp.name)/'work'
        ui=self.work/'deps/SDL2/src/video/uikit';self.ui=ui
        root=self.root
        fixtures={
          root/'graphics/managed-frame-followon/WindowHost.c': ('host','tmli_managed_fna_framework',[]),
          self.work/'deps/FNA3D/src/FNA3D_Driver_Vulkan.c': ('fna','tmli_legacy_fna3d',['-DFNA3D_DRIVER_VULKAN']),
          ui/'SDL_uikitwindow.m': ('[[SDL_uikitwindow alloc] initWithWindowScene:scene]','SDL2-static',[]),
          ui/'SDL_uikitvulkan.m': ('vk','SDL2-static',[]),
          ui/'SDL_uikitappdelegate.m': ('#import "SDL_uikit_managed_scene.inc"','SDL2-static',[]),
        }
        self.cmds=[]
        for p,(body,target,defs) in fixtures.items():
            p.parent.mkdir(exist_ok=True,parents=True);p.write_text(body)
            if target=='SDL2-static': defs=['-DTMLI_SDL2_SINGLE_SCENE=1','-DTMLI_SDL2_MANAGED_SCENE=1']
            self.cmds.append(dict(directory=str(self.work),file=str(p),arguments=[
                'clang',*defs,'-o','sdl2/CMakeFiles/'+target+'.dir/obj.o','-c',str(p)]))
        for p in [root/'graphics/ios-scene-adapter/SDL_uikit_managed_scene.inc',ui/'SDL_uikit_managed_scene.inc',ui/'SDL_uikit_managed_phase.h']:
            p.parent.mkdir(exist_ok=True,parents=True);p.write_text('fixture')

    def test_actual_object_and_inputs_required(self):
        self.assertTrue(self.verify(self.root,self.work,self.cmds)['sceneAdapterApplied'])
        with self.assertRaises(ValueError): self.verify(self.root,self.work,self.cmds[:-1])
        for arg in ('-DTMLI_SDL2_MANAGED_SCENE=1','sdl2/CMakeFiles/SDL2-static.dir/obj.o'):
            saved=self.cmds[-1]['arguments']
            self.cmds[-1]['arguments']=[s.replace(arg,'different') for s in saved]
            with self.assertRaises(ValueError): self.verify(self.root,self.work,self.cmds)
            self.cmds[-1]['arguments']=saved

    def test_real_window_and_matching_adapter(self):
        for p in (self.ui/'SDL_uikitwindow.m',self.ui/'SDL_uikit_managed_scene.inc'):
            before=p.read_text();p.write_text('stub')
            with self.assertRaises(ValueError): self.verify(self.root,self.work,self.cmds)
            p.write_text(before)
