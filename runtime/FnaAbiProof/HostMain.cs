// SPDX-License-Identifier: MIT
using System;
namespace TmlIos.FnaAbi {
    public static class HostMain {
        public static int Main() {
            string report = FnaImageBoundary.Run(Console.WriteLine); Console.WriteLine(report);
            return report.StartsWith("PASS ", StringComparison.Ordinal) ? 0 : 1;
        }
    }
}
