// SPDX-License-Identifier: MIT
using TmlIos.ManagedBoundary;

// This portable host harness tests data/callback handling, not an iOS API,
// an iPhone, engine compatibility, or native JIT.
const double reference = 812345678.0;
int callbacks = 0;
var good = ManagedBoundaryProbe.Exchange(() =>
{
    callbacks++;
    return reference + 0.25;
}, reference);

bool separate = typeof(ManagedBoundaryProbe).Assembly != typeof(Program).Assembly;
if (!separate || callbacks != 1 || !good.Passed || good.Items != 4 ||
    good.Bytes != 24 || good.Checksum != 3087 ||
    !good.RoundTripMatches || !good.ClockMatches)
{
    Console.Error.WriteLine("FAIL: closed-world assembly and callback fixture.");
    return 1;
}

foreach (double invalid in new[] { double.NaN, double.PositiveInfinity, reference + 11 })
{
    var bad = ManagedBoundaryProbe.Exchange(() => invalid, reference);
    if (bad.Passed || bad.ClockMatches || !bad.RoundTripMatches)
    {
        Console.Error.WriteLine("FAIL: invalid simulated callback accepted.");
        return 1;
    }
}

Console.WriteLine("PASS: distinct static managed assembly, callback once, 4 items, 24 bytes, checksum 3087; invalid synthetic clock rejected.");
Console.WriteLine("Host-only fixture. iOS P/Invoke and physical device native JIT are NOT VERIFIED.");
return 0;
