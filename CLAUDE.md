# ClaudeBar

macOS 14+ menu bar app for Claude usage. Built and installed locally.

```bash
./scripts/create-signing-cert.sh   # once
./scripts/install-local.sh         # release build, sign, install, launch
./scripts/run.sh                   # debug build (needs Xcode)
swift test                         # needs Xcode; CI runs this
```

Do not `swift run`. The binary has to be signed before launch (Keychain, login item).

`#Preview` stays inside `#if DEBUG`. Do not use SwiftUI glass button styles in the panel; they crash it. The backdrop is AppKit.
