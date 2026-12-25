// SPDX-License-Identifier: MIT
namespace Tmli.OriginalFixture;

// Original deterministic sample. No filesystem, UI, networking or code emission.
public static class Boot
{
    public static int Score(int seed, int ticks)
    {
        int value = seed;
        for (int i = 0; i < ticks; i++)
            value = (value * 3 + i + 1) % 97;
        return value;
    }
}
