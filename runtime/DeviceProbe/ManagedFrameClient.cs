// SPDX-License-Identifier: MIT
#if TMLI_MANAGED_GPU_HOST
using System;
using System.Runtime.InteropServices;

namespace TmlIos.DeviceProbe
{
    // The scene owns presentation scheduling and the native surface. A client
    // borrows those handles for one callback and returns control to UIKit.
    internal interface IManagedFrameClient : IDisposable
    {
        // True means the client deliberately ended. Do not call again.
        bool Draw(IntPtr device, IntPtr window, double activeSeconds, Action<string> log);
        string Summary { get; }
    }

    internal sealed class RgbFrameClient : IManagedFrameClient
    {
        private int phase, swaps;
        private double elapsed;
        private IntPtr pixel;
        public string Summary { get { return "exact RGBA reads=" + phase + "/3; swap requests=" + swaps; } }

        public bool Draw(IntPtr device, IntPtr window, double activeSeconds, Action<string> log)
        {
            if (phase >= 3) throw new InvalidOperationException("render client already finished");
            if (pixel == IntPtr.Zero) pixel = Marshal.AllocHGlobal(4);
            var color = new FnaDraw.Color {
                R = phase == 0 ? 1 : 0, G = phase == 1 ? 1 : 0, B = phase == 2 ? 1 : 0, A = 1 };
            FnaDraw.FNA3D_Clear(device, 1, ref color, 1, 0);
            FnaDraw.FNA3D_SwapBuffers(device, IntPtr.Zero, IntPtr.Zero, window);
            swaps++;
            elapsed += activeSeconds;
            if (elapsed < 2.0) return false;
            for (int i = 0; i < 4; i++) Marshal.WriteByte(pixel, i, 126);
            FnaDraw.FNA3D_ReadBackbuffer(device, 160, 90, 1, 1, pixel, 4);
            byte[] rgba = new byte[4];
            Marshal.Copy(pixel, rgba, 0, 4);
            string sample = string.Join(",", rgba);
            for (int i = 0; i < 4; i++) {
                int expected = i == phase || i == 3 ? 255 : 0;
                if (rgba[i] != expected) throw new InvalidOperationException(
                    "RGB phase " + phase + " read " + sample + "; channel " + i + " expected " + expected);
            }
            log("PASS GPU backbuffer phase " + phase + ": " + sample);
            phase++;
            elapsed = 0;
            return phase == 3;
        }

        public void Dispose()
        {
            if (pixel != IntPtr.Zero) Marshal.FreeHGlobal(pixel);
            pixel = IntPtr.Zero;
        }
    }

    internal static class FnaDraw
    {
#if TMLI_LINUX_RENDER_TEST
        private const string Image = "FNA3D";
#else
        private const string Image = "@rpath/FNA3D.framework/FNA3D";
#endif
        [StructLayout(LayoutKind.Sequential)]
        internal struct Color { public float R, G, B, A; }
        [DllImport(Image, CallingConvention = CallingConvention.Cdecl)]
        internal static extern void FNA3D_Clear(IntPtr device, int flags, ref Color color, float depth, int stencil);
        [DllImport(Image, CallingConvention = CallingConvention.Cdecl)]
        internal static extern void FNA3D_SwapBuffers(IntPtr device, IntPtr src, IntPtr dst, IntPtr window);
        [DllImport(Image, CallingConvention = CallingConvention.Cdecl)]
        internal static extern void FNA3D_ReadBackbuffer(IntPtr device, int x, int y, int w, int h, IntPtr data, int bytes);
    }
}
#endif
