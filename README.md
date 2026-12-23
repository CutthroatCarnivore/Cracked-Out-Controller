# Cutthroat Carnivore's Cracked Out Controller

**One app. One step. One picture.**

An open source controller for your Mac. Tell it what to do in plain words and it works the app for you. It's on a leash: you lock one app, it does one step, then it checks the screen and takes a picture so you can see what really happened. Use it from Terminal, or hand it to Claude Code or Codex.

```sh
cracked lock com.apple.calculator --expect 383
cracked go 'Calculate 246 + 137'
cracked unlock
```

No Skydive and no ChatGPT plan needed. The brain is Claude Code on your own account, or a local Ollama model.

## The leash

- **One app only.** Every click and key goes to the locked app and nowhere else. Locks run out after 15 minutes.
- **It asks first.** Buttons and menus like Send, Post, Pay, Delete or OK wait for your yes. So do buttons with no name, replacing text, and most keys, Return included.
- **It checks itself.** You say what text should be on screen when it's done. If it isn't there, the step doesn't count, whatever the brain says.
- **No misclicks from bad counting.** The brain has to give a button's number and its name. If they don't match, nothing gets clicked.
- **It quits.** Two misses in a row and the lock is done. Switch apps or press Control-C to stop it any time.
- **Off limits.** Password apps, terminals and System Settings can't be locked. Password, code and card fields can't be typed in, and password fields are never read.

It's still a beta driving a real app, and an app can use a harmless name for a button that isn't. Don't point it at anything you can't afford to have clicked wrong.

## You need

- macOS 14 or later, Apple silicon or Intel
- [Claude Code](https://claude.com/claude-code), signed in, or [Ollama](https://ollama.com) with a model you've downloaded
- Accessibility turned on for the app you run `cracked` from. For pictures, Screen Recording too. Both are in System Settings, Privacy & Security

## Install

```sh
cd "$(mktemp -d)"
curl -fLO https://github.com/CutthroatCarnivore/Cracked-Out-Controller/releases/download/v1.0.0-beta.2/cracked-out-controller-macos.tar.gz
curl -fLO https://github.com/CutthroatCarnivore/Cracked-Out-Controller/releases/download/v1.0.0-beta.2/SHA256SUMS
shasum -a 256 -c SHA256SUMS && tar -xzf cracked-out-controller-macos.tar.gz && bash install.sh
```

It goes in `~/.local/bin`. Use `bash install.sh claude` or `bash install.sh codex` to add the agent skill too. It isn't notarized by Apple, so if you download it in a browser, macOS may block it. The commands above avoid that, or build it yourself with `make` if you have Xcode's command line tools.

## Commands

| Command | What it does |
|---|---|
| `cracked status` | Check that everything is ready |
| `cracked lock APP --expect 'text'` | Lock one app by bundle ID |
| `cracked look` | Show the window and menu text the brain would see |
| `cracked go 'step'` | Do one step |
| `cracked go --dry-run 'step'` | Show the first moves without doing them |
| `cracked go --allow 'press button "Send"' 'step'` | Say yes to one exact move ahead of time |
| `cracked go --brain ollama --model NAME 'step'` | Keep it all on your Mac |
| `cracked log` | Last 20 steps |
| `cracked unlock` | Drop the lock |

## What it sends

The brain gets text only: your step, and the names and text in the locked app's front window and menus. With Claude Code that goes to Anthropic and counts toward your usage. With Ollama it stays on your Mac. Pictures and the log never leave your Mac. The log keeps the time, app and result, not your step. Pictures are in `~/Library/Application Support/CrackedOutController` until you delete them.

## What's been tested

Live on macOS 27.3 with Claude Code: Calculator, and adding and replacing text in TextEdit. Ollama and other apps haven't been tested yet. It reads apps through Accessibility, so games, canvases and apps that don't support it won't work. There's no voice yet.

## Credits

By Cutthroat Carnivore, with code written by Claude. Beta 1 was built on [skydive-cli](https://github.com/Wangnov/skydive-cli) by Wangnov (MIT). Beta 2 is a full rewrite that doesn't use it or contain any OpenAI code. Not made or endorsed by OpenAI, Anthropic or Wangnov. MIT License.
