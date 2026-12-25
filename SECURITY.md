# Security and ownership

This prototype runs with normal app isolation and does not include iOS security bypasses, private entitlements, or code-signing workarounds. Public CI builds are unsigned compile artifacts, not proof of installation, JIT, or game compatibility.

Do not commit Apple signing materials, authentication tokens, game binaries, copyrighted game assets, or third-party mod files. The diagnostic import UI does not execute or trust selected files. Any future mod-loading subsystem must establish its permissions and validate ownership/dependencies in a separately reviewed design.

Do not share sensitive logs publicly; redact personal/device identifiers.
