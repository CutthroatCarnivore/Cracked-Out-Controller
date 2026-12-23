# Cutthroat Carnivore's Cracked Out Controller

**One app. One step. One picture.**

Skydive, in the ChatGPT app, can drive your whole Mac. This puts a leash on it. You lock one app, send one step, and get a picture back so you can see what really happened. Use it from Terminal, or hand it to Claude Code or Codex.

```sh
cracked lock com.apple.calculator --expect '383 on the display'
cracked go 'Calculate 246 + 137 and leave the result showing'
cracked unlock
```

**This is a beta.** **Known issue: sending does not work with Skydive 26.1221 on macOS 27.3.** In a live test on 12/23/2026, Skydive's box opened but would not take typed text, so the controller stopped and sent nothing. No version of Skydive has completed a live step with this beta yet. The lock, approval and no-resend rules pass their tests.

## What it won't do

- **No lock, no step.** Each lock covers one app and runs out after 15 minutes.
- **No surprise sends.** Steps with words like send, post, pay or delete stop until you say yes.
- **No double taps.** If a step might have worked, it won't send another until you check.
- **No flailing.** Two misses in a row and it's done. If Skydive doesn't pick a step up in 10 seconds, it stops waiting.
- **No secrets.** Steps that mention passwords, codes or card numbers are refused.

These are seatbelts, not a sandbox. The tool reads the words in your step and tells Skydive to stay in one app. It can't force Skydive to obey or undo what it does. Stop Skydive from its own menu if it goes sideways.

## You need

- macOS 14 or later, Apple silicon or Intel
- The ChatGPT app with Skydive set up and open, with the menus in English. OpenAI decides which plans get Skydive, and steps count toward your usage
- Accessibility turned on for the app you run `cracked` from, plus Screen Recording for the pictures. Both are in System Settings, Privacy & Security

## Install

```sh
cd "$(mktemp -d)"
curl -fLO https://github.com/CutthroatCarnivore/Cracked-Out-Controller/releases/download/v1.0.0-beta.1/cracked-out-controller-macos.tar.gz
curl -fLO https://github.com/CutthroatCarnivore/Cracked-Out-Controller/releases/download/v1.0.0-beta.1/SHA256SUMS
shasum -a 256 -c SHA256SUMS && tar -xzf cracked-out-controller-macos.tar.gz && bash install.sh
```

It goes in `~/.local/bin`. Use `bash install.sh claude` or `bash install.sh codex` to add the agent skill too. The app isn't notarized by Apple, so if you download it in a browser, macOS may block it. The commands above avoid that, or you can build it yourself with `make` if you have Xcode's command line tools.

## Commands

| Command | What it does |
|---|---|
| `cracked status` | Is Skydive ready? |
| `cracked lock APP --expect '...'` | Lock one app by bundle ID |
| `cracked go 'step'` | Send one step and get a picture |
| `cracked go --dry-run 'step'` | Show exactly what would be sent |
| `cracked go --approved 'step'` | Send a step you already said yes to |
| `cracked check ID` | Look a step up again without resending it |
| `cracked log` | Last 20 steps |
| `cracked unlock` | Drop the lock |

Lock `screen` instead of an app only if you're fine with pictures of your whole main screen.

## Your stuff stays on your Mac

The log keeps the time, app and result, never the text of your step. Pictures stay in `~/Library/Application Support/CrackedOutController` until you delete them. This tool sends nothing anywhere itself, but Skydive is OpenAI's, so what it sees goes through them.

## Credits

The engine is a modified version of [skydive-cli](https://github.com/Wangnov/skydive-cli) by Wangnov, used under the MIT License. Its license is in `LICENSE-skydive-cli`. The lock, approval rules, no-resend rule, log and agent skill were added here, with code written by Claude.

Not made or endorsed by OpenAI or Wangnov. Skydive can change its private format in an update and break this. MIT License.
