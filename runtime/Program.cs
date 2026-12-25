// SPDX-License-Identifier: MIT
using System.Text.Json;
using TmlIos.Runtime;

if (args.Length == 1 && args[0] == "--help")
{
    Console.WriteLine("RuntimeProbe [--require-jit]");
    Console.WriteLine("Reports desktop-runtime capability; does not verify iPhone JIT.");
    return 0;
}

bool requireJit = args.Length == 1 && args[0] == "--require-jit";
if (args.Length != 0 && !requireJit)
{
    Console.Error.WriteLine("Invalid arguments. Use --help.");
    return 64;
}

RuntimeReport report = RuntimeProbe.Capture();
Console.WriteLine(JsonSerializer.Serialize(report, new JsonSerializerOptions
{
    PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
    WriteIndented = true
}));

if (report.ProbeStatus == "failed")
    return 1;
return requireJit && !report.HostJitProbePassed ? 2 : 0;
