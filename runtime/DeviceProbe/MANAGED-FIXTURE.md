# Physical C# startup and bundled-IL fixture

This optional iPhone probe uses the supported .NET 10 Mono interpreter build
property (https://learn.microsoft.com/en-us/dotnet/maui/macios/interpreter?view=net-maui-10.0).
It is **not a native JIT**, engine launch, mod loader or device entitlement test.

Build the original `../FixtureOriginal/FixtureOriginal.csproj` separately. The
packaging workflow bundles its bytes and expected SHA-256 as fixed resources,
not a project reference, normal managed dependency or download. On the device
the ordinary C# scene callback records startup. It verifies a separate static
managed assembly plus a native CoreFoundation callback, then checks the original
bundled IL's hash, absence of prior/static host reference, exact loaded identity,
entrypoint signature, and four computed values. Any mismatch or exception is a
failure, not evidence that dynamic loading worked. The SHA check compares the
two signed app resources; it is **not** an independent authenticity proof.

Use a valid standard development build/signature for the iPhone. On a fresh
launch, send the displayed final status and the `managed-probe-*.txt` file from
Files > On My iPhone > TML Runtime Probe. A truncated report identifies only
the last completed stage. `IsDynamicCodeSupported` and `IsDynamicCodeCompiled`
are diagnostic values, not a demonstration of native JIT compilation. No input
assets, mods, credentials, private APIs or networking are used.
