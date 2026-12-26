// SPDX-License-Identifier: MIT
#if TMLI_MANAGED_GPU_HOST
using System.Runtime.InteropServices;

namespace TmlIos.DeviceProbe;

internal static class GpuNative
{
    const string Image = "@rpath/FNA3D.framework/FNA3D";
    const CallingConvention Abi = CallingConvention.Cdecl;
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_ManagedSceneAttach(IntPtr scene);
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_ManagedScenePhase(IntPtr scene, int phase);
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_ManagedSceneGeometry(IntPtr scene);
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_ManagedSceneDetach(IntPtr scene);
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_FrameCreate(out IntPtr window, out IntPtr device);
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_FrameReady(int active);
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_FrameDrawable(out int width, out int height);
    [DllImport(Image, CallingConvention = Abi)] internal static extern int TMLI_FrameDestroy();
    [DllImport(Image, CallingConvention = Abi)] internal static extern IntPtr TMLI_FrameLastError();
    internal static void Check(int rc, string operation)
    {
        if (rc < 0) throw new InvalidOperationException(operation + " returned " + rc + ": " +
            Marshal.PtrToStringUTF8(TMLI_FrameLastError()));
    }
}
#endif
