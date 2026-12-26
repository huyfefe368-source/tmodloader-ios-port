// SPDX-License-Identifier: MIT
using System;
using System.IO;
using System.Runtime.InteropServices;

namespace TmlIos.FnaAbi
{
    // No SDL_Init, UIApplicationMain, window, or graphics-device creation.
    // Only known original 2x2 pixels are used in this synchronous fixture.
    public static class FnaImageBoundary
    {
#if TMLI_FNA_ABI_PROOF
        const string Lib = "@rpath/FNA3D.framework/FNA3D";
#else
        const string Lib = "FNA3D";
#endif
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate void WriteCb(IntPtr state, IntPtr data, int size);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int ReadCb(IntPtr state, IntPtr data, int size);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate void SkipCb(IntPtr state, int size);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int EofCb(IntPtr state);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] static extern uint FNA3D_LinkedVersion();
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] static extern void FNA3D_Image_SavePNG(
            WriteCb write, IntPtr context, int w, int h, int dstW, int dstH, IntPtr rgba);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] static extern IntPtr FNA3D_Image_Load(
            ReadCb read, SkipCb skip, EofCb eof, IntPtr context, out int w, out int h, out int len,
            int forcedW, int forcedH, byte zoom);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] static extern void FNA3D_Image_Free(IntPtr ptr);

        sealed class Transfer
        {
            public MemoryStream Stream = new MemoryStream();
            public bool Bad;
            public int Writes, Reads;
        }
        static Transfer Context(IntPtr p) { return GCHandle.FromIntPtr(p).Target as Transfer
            ?? throw new InvalidOperationException("Invalid callback context."); }
        const int Bound = 4096;
#if TMLI_FNA_ABI_PROOF
        [ObjCRuntime.MonoPInvokeCallback(typeof(WriteCb))]
#endif
        static void Write(IntPtr p, IntPtr data, int size)
        {
            Transfer st = Context(p);
            try
            {
                if (size < 0 || st.Stream.Length + size > Bound || data == IntPtr.Zero) { st.Bad = true; return; }
                byte[] b = new byte[size]; Marshal.Copy(data, b, 0, size);
                st.Stream.Write(b, 0, size); st.Writes++;
            }
            catch { st.Bad = true; } // never throw across the native callback
        }
#if TMLI_FNA_ABI_PROOF
        [ObjCRuntime.MonoPInvokeCallback(typeof(ReadCb))]
#endif
        static int Read(IntPtr p, IntPtr data, int size)
        {
            Transfer st = Context(p);
            try
            {
                if (size < 0 || st.Bad || data == IntPtr.Zero) { st.Bad = true; return 0; }
                int n = (int)Math.Min(size, st.Stream.Length - st.Stream.Position);
                if (n == 0) return 0;
                byte[] bytes = new byte[n]; n = st.Stream.Read(bytes, 0, n);
                Marshal.Copy(bytes, 0, data, n); st.Reads++; return n;
            }
            catch { st.Bad = true; return 0; }
        }
#if TMLI_FNA_ABI_PROOF
        [ObjCRuntime.MonoPInvokeCallback(typeof(SkipCb))]
#endif
        static void Skip(IntPtr p, int size)
        {
            Transfer st = Context(p);
            try
            {
                long pos = st.Stream.Position + size;
                if (pos < 0 || pos > st.Stream.Length) { st.Bad = true; return; }
                st.Stream.Position = pos;
            }
            catch { st.Bad = true; }
        }
#if TMLI_FNA_ABI_PROOF
        [ObjCRuntime.MonoPInvokeCallback(typeof(EofCb))]
#endif
        static int Eof(IntPtr p)
        {
            Transfer st = Context(p);
            try { return st.Bad || st.Stream.Position >= st.Stream.Length ? 1 : 0; }
            catch { st.Bad = true; return 1; }
        }
        // Cdecl trampolines are rooted for the full synchronous native calls.
        static readonly WriteCb WriteDelegate = Write;
        static readonly ReadCb ReadDelegate = Read;
        static readonly SkipCb SkipDelegate = Skip;
        static readonly EofCb EofDelegate = Eof;

        public static string Run(Action<string> record)
        {
            record("Stage: managed calls FNA3D_LinkedVersion");
            uint version = FNA3D_LinkedVersion();
            record("Observed FNA3D_LinkedVersion=" + version);
            if (version != 231000u) return "FAIL wrong FNA3D version " + version;
            byte[] expected = { 235, 11, 21, 255, 12, 221, 40, 255, 14, 24, 217, 255, 219, 201, 68, 255 };
            Transfer st = new Transfer();
            GCHandle state = GCHandle.Alloc(st);
            GCHandle input = default(GCHandle);
            IntPtr result = IntPtr.Zero;
            try
            {
                input = GCHandle.Alloc(expected, GCHandleType.Pinned);
                IntPtr p = GCHandle.ToIntPtr(state);
                record("Stage: native FNA3D PNG encode -> managed stream write callback");
                FNA3D_Image_SavePNG(WriteDelegate, p, 2, 2, 2, 2, input.AddrOfPinnedObject());
                byte[] compressed = st.Stream.ToArray();
                byte[] pngSignature = { 137, 80, 78, 71, 13, 10, 26, 10 };
                if (st.Bad || st.Writes == 0 || compressed.Length < 33) return "FAIL no encoded PNG";
                for (int i = 0; i < pngSignature.Length; i++)
                    if (compressed[i] != pngSignature[i]) return "FAIL wrong PNG signature";
                record("PNG signature matched; native PNG bytes=" + compressed.Length + "; managed writes=" + st.Writes);
                st.Stream.Position = 0;
                int w, h, len;
                record("Stage: native FNA3D PNG decode -> managed stream read callback");
                result = FNA3D_Image_Load(ReadDelegate, SkipDelegate, EofDelegate, p,
                    out w, out h, out len, -1, -1, 0);
                if (st.Bad || st.Reads == 0 || result == IntPtr.Zero || w != 2 || h != 2 || len != expected.Length)
                    return "FAIL dimensions, callback or native buffer";
                byte[] actual = new byte[len];
                Marshal.Copy(result, actual, 0, len);
                for (int i = 0; i < len; i++) if (actual[i] != expected[i]) return "FAIL pixel " + i;
                return "PASS C# -> FNA3D " + version + " -> C# callbacks: 2x2 RGBA 16/16; PNG " +
                    compressed.Length + " bytes, writes=" + st.Writes + " reads=" + st.Reads + ". Not GPU, JIT or game.";
            }
            finally
            {
                if (result != IntPtr.Zero)
                {
                    FNA3D_Image_Free(result);
                    record("Native image buffer released.");
                }
                if (input.IsAllocated) input.Free();
                state.Free(); st.Stream.Dispose();
            }
        }
    }
}
