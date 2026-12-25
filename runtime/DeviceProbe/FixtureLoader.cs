// SPDX-License-Identifier: MIT
using System.Reflection;
using System.Security.Cryptography;

namespace TmlIos.DeviceProbe;

internal static class FixtureLoader
{
    internal const string Name = "Tmli.OriginalFixture";
    internal const string FileName = "managed-fixture.ilbin";
    internal const string HashName = "managed-fixture.sha256";

    // Caller supplies only the fixed resource directory of this app's own
    // bundle. No document import, remote lookup, mod URL or code generation.
    public static bool Run(string resources, Action<string> record)
    {
        string stage = "fixture-resource";
        try
        {
            var file = new FileInfo(Path.Combine(resources, FileName));
            if (!file.Exists || file.Length < 1 || file.Length > 1024 * 1024)
                throw new InvalidDataException("Missing or out-of-range fixture.");
            var hashFile = new FileInfo(Path.Combine(resources, HashName));
            if (!hashFile.Exists || hashFile.Length < 64 || hashFile.Length > 66)
                throw new InvalidDataException("Missing or invalid digest file.");
            byte[] bytes = File.ReadAllBytes(file.FullName);
            string expected = File.ReadAllText(hashFile.FullName).Trim();
            string actual = Convert.ToHexString(SHA256.HashData(bytes));
            if (expected.Length != 64 || !String.Equals(expected, actual, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Digest mismatch.");
            record("PASS fixture SHA-256: " + actual + "; bytes=" + bytes.Length);

            stage = "fixture-isolation";
            bool referenced = typeof(FixtureLoader).Assembly.GetReferencedAssemblies().Any(a => a.Name == Name);
            bool preloaded = AppDomain.CurrentDomain.GetAssemblies().Any(a => a.GetName().Name == Name);
            if (referenced || preloaded)
                throw new InvalidOperationException($"Static reference={referenced}; preloaded={preloaded}.");
            record("PASS fixture not referenced by host and not already loaded.");

            stage = "load-bundled-IL";
            Assembly payload = Assembly.Load(bytes);
            var id = payload.GetName();
            if (id.Name != Name || id.Version != new Version(1,0,0,0))
                throw new InvalidDataException("Wrong fixture identity.");
            record("PASS runtime-loaded assembly: " + id.FullName);
            stage = "invoke-bundled-IL";
            MethodInfo? score = payload.GetType(Name + ".Boot", true)!.GetMethod("Score",
                BindingFlags.Public | BindingFlags.Static, null, new[] { typeof(int), typeof(int) }, null);
            if (score == null || score.DeclaringType?.Assembly != payload || score.ReturnType != typeof(int))
                throw new MissingMethodException("Unexpected entrypoint/signature.");
            (int seed, int ticks, int value)[] vectors = { (0, 0, 0), (1, 1, 4), (2, 3, 72), (4, 5, 84) };
            foreach (var (seed,ticks,value) in vectors)
            {
                object? result = score.Invoke(null,new object[] {seed,ticks});
                if (result is not int number || number != value)
                    throw new InvalidDataException($"Score({seed},{ticks})={result}; expected={value}.");
                record($"PASS Score({seed},{ticks})={number}");
            }
            record("PASS dynamically loaded original bundled IL invoked correctly. NOT a JIT test.");
            return true;
        }
        catch (Exception error)
        {
            Exception cause = error is TargetInvocationException { InnerException: { } inner } ? inner : error;
            record($"FAIL stage={stage}; {cause.GetType().Name}: {cause.Message}");
            return false;
        }
    }
}
