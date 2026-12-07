<h1 align="center">ClaudeBar</h1>

<p align="center">
  <b>Your Claude limits, right in the menu bar.</b><br>
  Designed to feel like it shipped with macOS.
</p>

<p align="center">
  A free, open-source <b>Claude usage tracker for macOS</b>: see your Claude Pro / Max / Ultra
  <b>rate limits</b> — the 5-hour session, the weekly limit and per-model limits like Fable —
  and how much <b>Claude Code</b> and chat have used, without opening claude.ai.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="Liquid Glass on macOS 26" src="https://img.shields.io/badge/Liquid%20Glass-macOS%2026-2c92e6">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white">
  <img alt="MIT" src="https://img.shields.io/badge/license-MIT-lightgrey">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
    <img alt="ClaudeBar panel open under its menu bar item" src="docs/screenshot-light.png" width="880">
  </picture>
</p>

## Install

```bash
git clone https://github.com/KyleKWKim/ClaudeBar.git && cd ClaudeBar
./scripts/create-signing-cert.sh   # once — keeps Keychain access across rebuilds
./scripts/install-local.sh         # builds, installs to /Applications, launches
```

Click the item in the menu bar → **Sign in with Claude**. That's it.
Needs only the Xcode Command Line Tools (`xcode-select --install`).

## Features

- **Two bars, one glance**  
  The menu bar shows your weekly limit on top and, below it, whichever detail limit is closest to cutting you off — the 5-hour session or a per-model limit like Fable — colored exactly like claude.ai.
- **Feels native**  
  Real Liquid Glass on macOS 26, the system shadow and rounded corners, the menu bar selection capsule — it sits next to Wi‑Fi and Control Center like it belongs there.
- **Reads like claude.ai**  
  Current session, Weekly limit · All models, and per-model limits like Fable — with claude.ai's own bar colors and thresholds (blue, amber from 75%, red from 90%), "N% used" and "Resets Mon 12:00 PM".
- **Behaves like a menu**  
  Opens under its item, closes on <kbd>Esc</kbd>, an outside click or switching apps. Expanding a section resizes smoothly, content pinned to the top.
- **Quiet**  
  No auto-updater, no background installer. Pull and re-run the install script when you want an update.
- **More than one account**  
  Switch accounts, borrow Claude Code's sign-in, and see a prepaid API credit balance. Usage refreshes every 5 minutes. Launch at login is optional.

## FAQ

**How do I check my Claude usage limit on Mac?** Install ClaudeBar and sign in — your session,
weekly and per-model usage stay in the menu bar and refresh every 5 minutes.

**Does it track Claude Code usage?** Yes. It reads the same limits Claude Code and claude.ai share,
shows which surfaces (Claude Code, chats, Cowork) used your week, and can sign in with Claude Code's
own credentials.

**When does my Claude limit reset?** Each row shows its reset time — "Resets in 2h 12m" for the
session, "Resets Mon 12:00 PM" for weekly limits.

Not affiliated with Anthropic.

<details>
<summary><b>Privacy</b></summary>

ClaudeBar signs in with OAuth (the same flow Claude Code uses) and reads usage from
`api.anthropic.com/api/oauth/usage`. Tokens live in your macOS Keychain and are refreshed
automatically. Nothing is sent anywhere except to Anthropic.
</details>

<details>
<summary><b>Code signing</b></summary>

The scripts sign with, in order: `CODE_SIGN_IDENTITY` → the local `ClaudeBar Local Signing`
certificate → an `Apple Development` certificate → ad-hoc. With a stable identity, macOS
remembers your Keychain **Always Allow**; with ad-hoc signing it asks again after every rebuild.
</details>

<details>
<summary><b>Development</b></summary>

```bash
./scripts/run.sh               # debug build + run (needs Xcode)
swift test                     # tests (needs Xcode; also run in CI)
./scripts/make-screenshots.sh  # regenerate the README images from demo data
```

`ClaudeBarUI` holds the models, services and views; `ClaudeBar` is the app with the
`AppDelegate` that owns the status item and the glass panel. Don't use `swift run` — the
binary has to be signed to reach the Keychain.
</details>

## License

MIT — © Kyungwon Kyle Kim. See [LICENSE](LICENSE).
