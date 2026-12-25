# Native export contract for the pinned managed FNA renderer

The [pinned public managed FNA3D binding](https://github.com/tModLoader/FNA/blob/2d16be6c66ffa9a157ff1bb50ffe215558b40394/src/Graphics/FNA3D.cs)
declares 85 Cdecl imports, 81 distinct entry points (SwapBuffers has four overloads and SetRenderTargets two).
`fna-managed-exports.txt` is the sorted set of API names, not game code or assets.
The optional offline provenance check is `python3 verify_managed_exports.py --binding /path/to/pinned/FNA3D.cs`; it requires the exact source SHA-256.
The pin's Linux library resolved all 81 entry points and its actual version API returned 231000 (23.10.0).
The original native device compile probe exported only vkGetInstanceProcAddr by design; local native C references are not evidence a managed runtime can look up those names.

On the Apple compile runner the linker retains and exports all 81 native symbols, and the post-link gate checks defined text symbols and separately the actual Mach-O dyld exports trie.
This checks symbol names, not every managed signature, layout, calling convention, or marshaling behavior.
The current FNA binding uses the logical library name FNA3D, not the main executable. A future actual iOS managed host must map that name to its own linked image through the managed toolchain's supported static P/Invoke/linking integration or link directly; having these native exports alone will not fix that.
There is no change to ownership checks, no game code, no JIT implementation, no device execution, and no claim that SDL2, FAudio, or Theorafile managed imports are satisfied.
