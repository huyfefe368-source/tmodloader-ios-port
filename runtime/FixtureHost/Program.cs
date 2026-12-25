// SPDX-License-Identifier: MIT
using TmlIos.DeviceProbe;

// Run against the freshly compiled original sample only.
if (args.Length != 1) throw new ArgumentException("Expected original sample resource directory.");
var scratch = Directory.CreateTempSubdirectory("tmli-fixture-host-");
try
{
    static void Check(string dir, bool expected, string token)
    {
        List<string> log = new();
        bool actual = FixtureLoader.Run(dir, line => { log.Add(line); Console.WriteLine(line); });
        if (actual != expected || !log.Any(l => l.Contains(token,StringComparison.Ordinal)))
            throw new InvalidDataException("Unexpected fixture test result: " + token);
    }
    Check(scratch.FullName, false, "Missing or out-of-range fixture.");
    File.Copy(Path.Combine(args[0],FixtureLoader.FileName), Path.Combine(scratch.FullName,FixtureLoader.FileName));
    File.WriteAllText(Path.Combine(scratch.FullName,FixtureLoader.HashName), new string('0',64));
    Check(scratch.FullName, false, "Digest mismatch.");
    Check(args[0],true,"PASS dynamically loaded");
    Check(args[0],false,"preloaded=True");
    Console.WriteLine("PASS: host fixture positive and negative tests (not iOS or native JIT).");
    return 0;
}
finally { scratch.Delete(true); }
