# Claude Usage Bar

A macOS menu bar app that shows how much of your Claude plan you have used, and how many tokens
Claude Code has used on this Mac.

## What it shows

**In the menu bar:** the plan limit closest to running out, with today's Claude Code output tokens
underneath. If there is no plan reading from the last 15 minutes, only the tokens are shown. **Settings**
in the panel changes what both lines show.

**In the panel** (click the menu bar item):

- Session (5-hour) and weekly plan limits, with reset times. These cover all Claude apps.
- A forecast for each limit: how full it will be at the reset, or when it will run out, if you carry
  on at the average pace since the last reset. It appears after a tenth of the time has passed: half
  an hour into a session, or about 17 hours into a week.
- Extra-usage spend this month against its cap, if your account has extra usage turned on.
- This week's usage by app, as a share of the weekly limit.
- Claude Code output on this Mac: today, last 7 days and this month. Arrows compare each with the same
  stretch before it (yesterday, the previous 7 days, last month) up to the same time, if the logs go back
  that far.
- Today's tokens by type, a 7-day chart, history, and the top models, projects and sessions. Click a
  title to open or close its section, or hide it altogether in **Settings**.
- An estimate of what those tokens would have cost through the API, with this month's by model and project.

**History** shows output for the last 12 weeks or months, and the highest point your weekly plan limit
reached each week. Output comes from Claude Code's logs, which it deletes after 30 days unless you
raise `cleanupPeriodDays` in its settings. The weekly highs are recorded only while the app runs,
starting from when you first use this version. **Export** saves every day or month in the logs as a CSV
file for a spreadsheet.

**Sessions** are named as in Claude Code. Click one to continue it in Terminal. This opens a copy with the
whole history (`claude --resume … --fork-session`), because two programs writing to one session can lose
messages, and the original may still be open somewhere.

**Estimated API cost** uses the list prices in `Pricing.swift`, which have to be updated by hand. It
covers tokens only, and names any model whose price it doesn't know. It isn't what you pay: that's your
plan.

**As notifications**, if you turn on **Send notifications** in **Settings**. macOS asks for permission the
first time. You can choose the levels and which of these you get:

- each time a plan limit or your extra-usage cap passes one of the levels;
- when a plan limit that is at least half used is on course to run out well before it resets;
- when a plan limit that passed the highest level resets;
- when the weekly limit resets: a summary of the week, with its tokens, busiest project and estimated cost.

The main figures count output tokens: what Claude wrote. The totals beside them add input and cache,
and are mostly cache reads. Neither is a measure of cost.

## Install

You need macOS 13 or later, a recent Xcode or its Command Line Tools (built and
tested with Swift 6.3), and
[Claude Code](https://claude.com/claude-code), logged in with a Claude subscription.

```bash
mkdir -p ~/Applications
./build.sh
```

This builds the app, installs it as `~/Applications/ClaudeUsageBar.app` (replacing any earlier
copy) and opens it. To start it automatically, turn on **Launch at login** in **Settings**.

## How it works

| Data | Source | Refreshed |
| --- | --- | --- |
| Tokens | Claude Code's session logs in `~/.claude/projects` | Every minute, and when the panel opens |
| Plan limits | The endpoint behind Claude Code's `/usage` command | Every 5 minutes, and when the panel opens if they are over 2 minutes old |

The plan limits endpoint is undocumented, so it may change without notice. If it does, the panel
shows an error and the token counts keep working. If the server says the app is asking too often, the app
waits 5 minutes, then 10, 20 and 40, or as long as the server asks. **Refresh** doesn't cut that short.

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
- **Only a token count is shown.** Open the panel to see why the plan limits aren't available. If it says
  when it will try again, wait until then; otherwise click **Refresh** or log in.
- **"Couldn't find the claude command."** The app looks in `~/.local/bin`, `~/.claude/local`,
  `/opt/homebrew/bin` and `/usr/local/bin`.

## Tests

```bash
./test.sh
```

GitHub also runs them on every push to `main` and every pull request.

They use made-up logs and stand-ins for the server, the `claude` command and notifications, and never
touch your real logs or login. How the panel looks and the real browser sign-in are not covered.

## Code

The app is in `Sources/ClaudeUsageBar`, and its tests are in `Tests`:

| File | Purpose |
| --- | --- |
| `App.swift`, `MenuBarLabel.swift`, `MenuBarSettings.swift` | Menu bar item |
| `UsagePanel.swift`, `SettingsWindow.swift` | Panel and settings |
| `UsageStore.swift` | State, refresh timers and login handling |
| `LogScanner.swift`, `Usage.swift` | Reading session logs and adding up tokens |
| `PlanUsage.swift`, `Forecast.swift` | Plan limits, and where they are heading |
| `Pricing.swift`, `UsageExport.swift` | Estimated cost, and saving totals as a spreadsheet file |
| `LimitHistory.swift` | Each week's highest plan usage |
| `LimitAlerts.swift`, `WeekSummary.swift`, `Notifier.swift` | Deciding when to alert, and showing notifications |
| `ClaudeCLI.swift` | Renewing the login, signing in and continuing sessions through Claude Code |

The icon is drawn by `Icon/make-icon.swift`; its first lines say how to rebuild it.
