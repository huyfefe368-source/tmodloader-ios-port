// SPDX-License-Identifier: MIT
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.CompilerServices;
using System.Text;

namespace TmlIos.ManagedBoundary
{
    // Ordinary closed-world managed module, referenced during build.
    // No assembly loading, code generation, filesystem, network, or game code.
    public sealed class BoundaryResult
    {
        internal BoundaryResult(int items, int bytes, int checksum,
            bool roundTripMatches, bool clockMatches)
        {
            Items = items;
            Bytes = bytes;
            Checksum = checksum;
            RoundTripMatches = roundTripMatches;
            ClockMatches = clockMatches;
        }

        public int Items { get; }
        public int Bytes { get; }
        public int Checksum { get; }
        public bool RoundTripMatches { get; }
        public bool ClockMatches { get; }

        public bool Passed => Items == 4 && Bytes == 24 && Checksum == 3087 &&
                              RoundTripMatches && ClockMatches;
    }

    public static class ManagedBoundaryProbe
    {
        private const int Marker = 0x544D4C42;

        // Test the static reference boundary and a callback supplied by the host,
        // including primitive values, a generic collection and a byte stream.
        // It does not inspect or execute user-selected assemblies.
        [MethodImpl(MethodImplOptions.NoInlining)]
        public static BoundaryResult Exchange(Func<double> readPlatformClock,
            double expectedReferenceSeconds)
        {
            if (readPlatformClock == null)
                throw new ArgumentNullException(nameof(readPlatformClock));

            var sent = new List<int> { 37, -11, 1024, 0 };
            using var stream = new MemoryStream();
            using (var writer = new BinaryWriter(stream, Encoding.UTF8, leaveOpen: true))
            {
                writer.Write(Marker);
                writer.Write(sent.Count);
                foreach (int value in sent)
                    writer.Write(value);
            }

            int bytes = checked((int)stream.Length);
            stream.Position = 0;
            using var reader = new BinaryReader(stream, Encoding.UTF8, leaveOpen: true);
            bool matches = reader.ReadInt32() == Marker;
            int count = reader.ReadInt32();
            matches &= count == sent.Count;
            // Only the fixed, self-produced payload is accepted, including size.
            if (count != sent.Count || bytes != 24)
                return new BoundaryResult(count, bytes, 0, false, false);

            int checksum = 0;
            for (int i = 0; i < count; i++)
            {
                int value = reader.ReadInt32();
                matches &= value == sent[i];
                checksum += (i + 1) * value;
            }
            matches &= stream.Position == stream.Length;

            // The caller provides a normal platform API (on iOS, the Apple
            // public CoreFoundation time function). It is not a JIT facility.
            double actual = readPlatformClock();
            bool validClock = IsFinite(expectedReferenceSeconds) && IsFinite(actual) &&
                              Math.Abs(expectedReferenceSeconds - actual) <= 10.0;
            return new BoundaryResult(count, bytes, checksum, matches, validClock);
        }

        private static bool IsFinite(double value) =>
            !double.IsNaN(value) && !double.IsInfinity(value);
    }
}
