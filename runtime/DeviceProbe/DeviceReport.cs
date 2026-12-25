// SPDX-License-Identifier: MIT
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using TmlIos.ManagedBoundary;
#if TML_X64_SIMULATOR
using System.Reflection.Emit;
#endif

namespace TmlIos.DeviceProbe;

public static class DeviceReport
{
    public static string Render()
    {
        bool supported = RuntimeFeature.IsDynamicCodeSupported;
        bool compiled = RuntimeFeature.IsDynamicCodeCompiled;
        // This checks ordinary pre-existing managed code, not a JIT.
        int[] values = { Arithmetic(2), Arithmetic(-4), Arithmetic(0) };
        bool arithmeticOk = values.SequenceEqual(new[] { 13, -5, 7 });
        string boundary = InspectManagedBoundary();

#if TML_X64_SIMULATOR
        string target = "Intel iOS simulator build";
        string dynamicProbe = ProbeIntelSimulator();
#elif TML_ARM64_SIMULATOR
        string target = "ARM64 iOS simulator build";
        string dynamicProbe = "SKIPPED: platform does not permit native dynamic code.";
#elif TML_IOS_DEVICE
        string target = "iOS physical-device build";
        string dynamicProbe = "BLOCKED: standard iOS device runtime does not permit native dynamic code.";
#else
        string target = "Unknown build target";
        string dynamicProbe = "SKIPPED: unrecognized target.";
#endif
#if DEBUG
        const string configuration = "Debug";
#else
        const string configuration = "Release";
#endif

        return string.Join("\n", new[]
        {
            "TML managed runtime diagnostic",
            "Not Terraria or a full mod loader",
            "",
            "Target: " + target,
            "Build configuration: " + configuration,
            "Runtime identifier: " + RuntimeInformation.RuntimeIdentifier,
            "OperatingSystem.IsIOS: " + OperatingSystem.IsIOS(),
            "Framework: " + RuntimeInformation.FrameworkDescription,
            "OS: " + RuntimeInformation.OSDescription,
            "OS architecture: " + RuntimeInformation.OSArchitecture,
            "Process architecture: " + RuntimeInformation.ProcessArchitecture,
            "",
            "IsDynamicCodeSupported: " + supported,
            "IsDynamicCodeCompiled: " + compiled,
            "Ordinary managed arithmetic: " + (arithmeticOk ? "PASS" : "FAIL") +
                " (" + string.Join(", ", values) + ")",
            "The ordinary arithmetic is NOT evidence of JIT.",
            "Ordinary static managed assembly + public native callback: " + boundary,
            "This is not dynamic mod loading, FNA, or native JIT.",
            "",
            "Generated arithmetic probe: " + dynamicProbe,
            "",
            "Physical iPhone native JIT verified: NO",
            "Mandatory device JIT release gate: NOT MET",
            "An interpreter or simulator is not native device JIT."
        });
    }

    private static int Arithmetic(int x) => 3 * x + 7;

    // Public CoreFoundation function, normal C ABI/double return. This does
    // not request executable memory, special capabilities or private APIs.
    [DllImport(ObjCRuntime.Constants.CoreFoundationLibrary,
        EntryPoint = "CFAbsoluteTimeGetCurrent", CallingConvention = CallingConvention.Cdecl)]
    private static extern double CFAbsoluteTimeGetCurrent();

    private static string InspectManagedBoundary()
    {
        try
        {
            bool separate = typeof(ManagedBoundaryProbe).Assembly != typeof(DeviceReport).Assembly;
            var epoch = new DateTimeOffset(2001, 1, 1, 0, 0, 0, TimeSpan.Zero);
            double expected = (DateTimeOffset.UtcNow - epoch).TotalSeconds;
            // The managed library calls back into this iOS host, which invokes
            // the documented Apple framework API via ordinary P/Invoke.
            var result = ManagedBoundaryProbe.Exchange(CFAbsoluteTimeGetCurrent, expected);
            return (separate && result.Passed ? "PASS" : "FAIL") +
                $"; distinct assembly={separate}; items={result.Items}; bytes={result.Bytes}" +
                $"; checksum={result.Checksum}; stream={result.RoundTripMatches}" +
                $"; CoreFoundation clock={result.ClockMatches}";
        }
        catch (Exception ex)
        {
            return "FAIL (" + ex.GetType().Name + ")";
        }
    }

#if TML_X64_SIMULATOR
    private static string ProbeIntelSimulator()
    {
        // Only the Intel simulator target includes this fixture. Check actual
        // process architecture and both runtime flags before any dynamic code.
        if (RuntimeInformation.ProcessArchitecture != Architecture.X64 ||
            !RuntimeFeature.IsDynamicCodeSupported ||
            !RuntimeFeature.IsDynamicCodeCompiled)
            return "SKIPPED: compiled dynamic code unavailable.";

        try
        {
            var method = new DynamicMethod("SimulatorArithmetic", typeof(int),
                new[] { typeof(int) });
            var il = method.GetILGenerator();
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldc_I4_3);
            il.Emit(OpCodes.Mul);
            il.Emit(OpCodes.Ldc_I4_7);
            il.Emit(OpCodes.Add);
            il.Emit(OpCodes.Ret);
            var evaluate = (Func<int, int>)method.CreateDelegate(typeof(Func<int, int>));
            return evaluate(2) == 13 && evaluate(-4) == -5 && evaluate(0) == 7
                ? "PASS (Intel simulator only)"
                : "FAIL (unexpected result)";
        }
        catch (Exception ex)
        {
            return "FAIL (" + ex.GetType().Name + ")";
        }
    }
#endif
}
