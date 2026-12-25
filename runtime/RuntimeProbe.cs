// SPDX-License-Identifier: MIT
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Reflection.Emit;

namespace TmlIos.Runtime;

public sealed record RuntimeReport(
    string Scope,
    string Framework,
    string OS,
    string OSArchitecture,
    string ProcessArchitecture,
    bool IsDynamicCodeSupported,
    bool IsDynamicCodeCompiled,
    string ProbeStatus,
    int[]? FixtureResults,
    string? ErrorType,
    bool HostJitProbePassed,
    bool IosDeviceJitVerified);

public static class RuntimeProbe
{
    // This diagnostic is for a standard desktop CLR only, not an iOS runtime.
    public static RuntimeReport Capture()
    {
        bool supported = RuntimeFeature.IsDynamicCodeSupported;
        bool compiled = RuntimeFeature.IsDynamicCodeCompiled;

        RuntimeReport Result(string status, int[]? values = null, string? error = null) =>
            new(
                "desktop-host-only",
                RuntimeInformation.FrameworkDescription,
                RuntimeInformation.OSDescription,
                RuntimeInformation.OSArchitecture.ToString(),
                RuntimeInformation.ProcessArchitecture.ToString(),
                supported, compiled, status, values, error,
                HostJitProbePassed: status == "passed",
                IosDeviceJitVerified: false);

        // Fail closed outside the supported desktop scope, including Apple device
        // targets, even if a runtime advertises a dynamic-code feature.
        if (OperatingSystem.IsIOS() || OperatingSystem.IsTvOS() ||
            OperatingSystem.IsWatchOS() || OperatingSystem.IsMacCatalyst() ||
            OperatingSystem.IsAndroid() ||
            !(OperatingSystem.IsWindows() || OperatingSystem.IsLinux() ||
              OperatingSystem.IsMacOS()))
            return Result("skipped-non-desktop");

        if (!RuntimeFeature.IsDynamicCodeSupported ||
            !RuntimeFeature.IsDynamicCodeCompiled)
            return Result("skipped-dynamic-code-unavailable");

        try
        {
            // Anonymous in-process managed method; no external assembly, file,
            // executable-memory API or private-member access.
            // f(x) = 3*x + 7; the IL is fixed and authored for this fixture.
            var method = new DynamicMethod("ArithmeticFixture", typeof(int),
                new[] { typeof(int) });
            ILGenerator il = method.GetILGenerator();
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldc_I4_3);
            il.Emit(OpCodes.Mul);
            il.Emit(OpCodes.Ldc_I4_7);
            il.Emit(OpCodes.Add);
            il.Emit(OpCodes.Ret);

            var evaluate = (Func<int, int>)method.CreateDelegate(typeof(Func<int, int>));
            int[] results = { evaluate(2), evaluate(-4), evaluate(0) };
            return results.SequenceEqual(new[] { 13, -5, 7 })
                ? Result("passed", results)
                : Result("failed", results, "UnexpectedFixtureResult");
        }
        catch (Exception exception)
        {
            // A capability flag is not proof: an ordinary runtime failure is
            // reported as a failed probe rather than a successful fallback.
            return Result("failed", error: exception.GetType().Name);
        }
    }
}
