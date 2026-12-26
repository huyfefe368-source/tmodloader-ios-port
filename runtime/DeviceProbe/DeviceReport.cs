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
    private static string Render(out bool baselinePassed)
    {
        bool supported = RuntimeFeature.IsDynamicCodeSupported;
        bool compiled = RuntimeFeature.IsDynamicCodeCompiled;
        // This checks ordinary pre-existing managed code, not a JIT.
        int[] values = { Arithmetic(2), Arithmetic(-4), Arithmetic(0) };
        bool arithmeticOk = values.SequenceEqual(new[] { 13, -5, 7 });
        string boundary = InspectManagedBoundary();
        baselinePassed = arithmeticOk && boundary.StartsWith("PASS", StringComparison.Ordinal);

#if TML_X64_SIMULATOR
        string target = "Intel iOS simulator build";
        string dynamicProbe = ProbeIntelSimulator();
#elif TML_ARM64_SIMULATOR
        string target = "ARM64 iOS simulator build";
        string dynamicProbe = "SKIPPED: platform does not permit native dynamic code.";
#elif TML_IOS_DEVICE
        string target = "iOS physical-device build";
        string dynamicProbe = "NOT ATTEMPTED: no generated native code in this physical-device probe.";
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
            "This static boundary does not demonstrate mod loading, FNA, or native JIT.",
            "",
            "Generated arithmetic probe: " + dynamicProbe,
            "",
            "Physical iPhone native JIT verified: NO",
            "Mandatory device JIT release gate: NOT MET",
            "An interpreter or simulator is not native device JIT."
        });
    }

    // Keep a single fixture invocation per process; a new process gets a new
    // report. Reconnecting a scene must not preload or invoke it twice.
    private static readonly Lazy<string> Capture = new(RunOnce);
    public static string GetOrRun() => Capture.Value;

    private static string RunOnce()
    {
#if TMLI_FNA_ABI_PROOF
        string name = $"managed-fna-{Guid.NewGuid():N}.txt";
#else
        string name = $"managed-probe-{Guid.NewGuid():N}.txt";
#endif
        var lines = new List<string>();
        StreamWriter? writer = null;
        try
        {
            string docs = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            Directory.CreateDirectory(docs);
            writer = new StreamWriter(new FileStream(Path.Combine(docs, name), FileMode.CreateNew,
                FileAccess.Write, FileShare.Read)) { AutoFlush = true };
        }
        catch (Exception ex)
        {
            lines.Add("Could not create Files report: " + ex.GetType().Name);
        }

        void Record(string text)
        {
            lines.Add(text);
            if (writer == null) return;
            try { writer.WriteLine(text); }
            catch (Exception ex)
            {
                lines.Add("Report persistence failed: " + ex.GetType().Name);
                try { writer.Dispose(); } catch { }
                writer = null;
            }
        }

        try
        {
    #if TMLI_FNA_ABI_PROOF
            Record("ORIGINAL MANAGED + NATIVE FNA ABI / NOT TERRARIA");
#else
            Record("ORIGINAL MANAGED DEVICE DIAGNOSTIC / NOT TERRARIA");
#endif
            Record("Started UTC: " + DateTimeOffset.UtcNow.ToString("O"));
            Record("Report: Files > On My iPhone > this app > " + name);
            Record("STARTED: ordinary C# scene callback entered (not a fixture pass).");
            Record(Render(out bool baseOk));
#if TMLI_BUNDLED_FIXTURE
            Record("Build: official .NET 10 Mono device interpreter enabled; not native JIT.");
            string? resources = Foundation.NSBundle.MainBundle.ResourcePath;
            bool loaded = resources != null && FixtureLoader.Run(resources, Record);
            if (resources == null) Record("FAIL: app bundle has no resource path.");
            Record(baseOk && loaded
                ? "FINAL MANAGED FIXTURE PASS (startup, native callback, runtime-loaded bundled IL)."
                : "FINAL MANAGED FIXTURE FAIL. See individual stages above.");
#if TMLI_FNA_ABI_PROOF
            Record("Stage: same-process managed/native FNA3D image ABI (not display or JIT)");
            try
            {
                string abi = TmlIos.FnaAbi.FnaImageBoundary.Run(Record);
                Record(abi);
                bool ok = baseOk && loaded && abi.StartsWith("PASS ", StringComparison.Ordinal);
                Record(ok
                    ? "FINAL MANAGED FNA ABI PASS (C#, bundled IL, FNA3D PNG callbacks and 16/16 RGBA)."
                    : "FINAL MANAGED FNA ABI FAIL. See stages above.");
            }
            catch (Exception error)
            {
                Record("FINAL MANAGED FNA ABI FAIL: " + error.GetType().Name + ": " + error.Message);
            }
#endif
#else
            Record("FIXTURE SKIPPED: this build does not include the optional owned IL sample.");
            Record(baseOk ? "FINAL STATIC BASELINE PASS; dynamic loading not tested."
                          : "FINAL STATIC BASELINE FAIL; dynamic loading not tested.");
#endif
            Record("No engine, game, mod compatibility or physical native JIT demonstrated.");
        }
        catch (Exception ex)
        {
            Record("FINAL MANAGED FIXTURE FAIL: " + ex.GetType().Name + ": " + ex.Message);
        }
        finally { try { writer?.Dispose(); } catch { } }
        return string.Join("\n", lines);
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
