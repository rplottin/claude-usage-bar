# Claude Usage Bar

A macOS menu bar app that shows how much of your Claude plan you have used, and how many tokens
Claude Code has used on this Mac.

## What it shows

**In the menu bar:** the plan limit closest to running out, with today's Claude Code tokens
underneath. If there is no plan reading from the last 15 minutes, only the tokens are shown.

**In the panel** (click the menu bar item):

- Session (5-hour) and weekly plan limits, with reset times. These cover all Claude apps.
- Extra-usage spend this month against its cap, if your account has extra usage turned on.
- This week's usage by app, as a share of the weekly limit.
- Claude Code tokens on this Mac: today, last 7 days and this month.
- Today's tokens by type, a 7-day chart, and the top models and projects.

**As notifications**, if you tick **Alert me at 75% and 90% of a limit** in the panel: one alert each
time a plan limit or your extra-usage cap passes 75% and 90%, and one when a plan limit that passed
90% resets. macOS asks for permission the first time.

Token totals include cache reads, which usually make up most of the count. They are not a measure
of cost.

## Install

You need macOS 13 or later, a Swift 5.9+ toolchain (Xcode or its Command Line Tools), and
[Claude Code](https://claude.com/claude-code), logged in with a Claude subscription.

```bash
mkdir -p ~/Applications
./build.sh
```

This builds the app, installs it as `~/Applications/ClaudeUsageBar.app` (replacing any earlier
copy) and opens it. To start it automatically, tick **Launch at login** in the panel.

## How it works

| Data | Source | Refreshed |
| --- | --- | --- |
| Tokens | Claude Code's session logs in `~/.claude/projects` | Every minute |
| Plan limits | The endpoint behind Claude Code's `/usage` command | Every 5 minutes |

The plan limits endpoint is undocumented, so it may change without notice. If it does, the panel
shows an error and the token counts keep working.

### Login

The app has no login of its own. It reads Claude Code's access token from the macOS Keychain, sends
it only to `api.anthropic.com`, and never changes it.

- **When the token expires,** the app runs `claude auth status`, which makes Claude Code renew it.
  This sends no message to a model.
- **When the login itself has ended,** the panel shows **Log in to Claude Code…**. It opens Terminal
  and runs `claude auth login`, and the panel updates once you have signed in.

## Troubleshooting

- **The menu bar item is missing.** On a MacBook with a notch, macOS hides items that don't fit.
  Hold ⌘ and drag the item towards the clock, on another display if you can't see it on this one,
  or remove items you don't need.
- **Only a token count is shown.** Open the panel to see why the plan limits aren't available, then
  click **Refresh** or log in.
- **"Couldn't find the claude command."** The app looks in `~/.local/bin`, `~/.claude/local`,
  `/opt/homebrew/bin` and `/usr/local/bin`.

## Tests

```bash
./test.sh
```

They cover token counting, plan limits, stale readings, alerts, login handling and the panel's
height, using made-up logs and stand-ins for the server, the `claude` command and notifications. They
never touch your real logs or login. How the panel looks and the real browser sign-in are not covered.

## Code

The app is in `Sources/ClaudeUsageBar`, and its tests are in `Tests`:

| File | Purpose |
| --- | --- |
| `App.swift`, `MenuBarLabel.swift` | Menu bar item |
| `UsagePanel.swift` | Panel |
| `UsageStore.swift` | State, refresh timers and login handling |
| `LogScanner.swift`, `Usage.swift` | Reading session logs and adding up tokens |
| `PlanUsage.swift` | Plan limits |
| `LimitAlerts.swift`, `Notifier.swift` | Deciding when to alert, and showing notifications |
| `ClaudeCLI.swift` | Renewing the login and signing in through Claude Code |
