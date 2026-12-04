# Shinchoku for Noctalia

A Noctalia 5.6.0 widget for Shinchoku vocabulary activity and recurring tasks. Left-click the bar widget to open the dashboard. Right-click a visible task to start, pause, or resume its focus timer.

## Connect Shinchoku

In the left pane, choose **Connect to Shinchoku** and enter your server URL, username, and password. New connections default to Japanese (`ja`). Clear **Language** to use the account's dashboard language. The gear reopens connection settings, and the refresh button updates the figures on demand.

The pane shows today's vocabulary activity, this week's total, the difference from the same days last week, last week's full total, and days with activity. Dates use UTC and weeks start on Monday. The figures match Shinchoku's server-readable daily vocabulary series. Opening imports count toward activity and absolute checkpoints are skipped. Private encrypted entries are outside that series. Python 3 is required for sign-in to accounts enrolled in password-based encryption.

The connection settings, including the password, are stored in owner-only `shinchoku.json` under `~/.config/shinchoku-noctalia/` (or under `$XDG_CONFIG_HOME` if set). Remote connections use HTTPS. Plain HTTP is available for loopback development servers.

## Manage tasks

Use **+** to add a task and the pencil to edit it. The switch enables or disables a task. Task files use the Taskview TOML format and live in `config.toml` in the same directory. The file button opens it in your editor.

- Use the play or pause button in the panel, or right-click the task in the bar, to control its timer.
- Use the checkmark to complete a task after starting its timer. Use the × to dismiss an overdue occurrence even if its timer was never started. The preceding overdue occurrence stays available in the panel after the next one starts.
- A dismissal applies to that occurrence only. Future occurrences continue on schedule.
- Scheduled launches, deadline checks, notifications, and timer state work independently of the Shinchoku connection.

Each `[[task]]` takes a name, local `start` and `end` times in `HH:MM`, and a repeat rule. Rules include `daily`, `weekdays`, `weekends`, weekday names, and monthly rules such as `monthly on 31`. An end before the start runs into the following day. Optional fields include a stable `id`, an `icon`, `enabled`, `hide_when_completed`, `show_before_start` (for example `5m`), `launch_command`, and `completion_check_command`. Deadline checks should exit with 0 for completed, 1 for incomplete, or any other status for an error. See [the example task](config.example.toml).

## Install

With Noctalia 5.6.0 running, install from the repository root.

```sh
plugin_dir="${XDG_DATA_HOME:-$HOME/.local/share}/noctalia/plugins/shinchoku-noctalia"
install -d "$plugin_dir"
install -m644 plugin.toml *.luau derive_credential.py "$plugin_dir/"
noctalia msg config-reload
noctalia msg plugins enable tensake/shinchoku-noctalia
```

Add **Shinchoku** in Noctalia's bar settings, or define this widget and place `shinchoku_noctalia` in a bar's layout.

```toml
[widget.shinchoku_noctalia]
type = "tensake/shinchoku-noctalia:dashboard"
```

To migrate Taskview, disable its scheduler before enabling Shinchoku. Copy Taskview's `config.toml` from the old config directory into the new one, and copy `state.json` from the `tensake/taskview` to the `tensake/shinchoku-noctalia` plugin data directory. Noctalia normally stores these under `~/.local/state/noctalia/plugins/data/`. Copying preserves saved timers and notification claims.

## Development

The task scheduler and statistics poller run as separate Noctalia services. The panel and widget consume their published state, and the stats service uses Noctalia's native HTTP client. Task scheduling and the UTC vocabulary aggregation are factored into modules that can be exercised offline.

```sh
noctalia plugins lint .
TZ=UTC lua tests/regression.lua
```

Task scheduling and the original widget controls are adapted from [Taskview](https://github.com/tensake/taskview-noctalia-plugin).
