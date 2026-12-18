# omarchy-bouncer

See what your coding agents are running, why the next job is waiting, and how much memory is still free.
Control Bouncer from the [Omarchy](https://omarchy.org) bar.

For example, two agents need the same build slot. Bouncer starts the first build and queues the tests.
If you need the machine for a demo, choose **Hold** and turn off **Pause running jobs**. The build can finish
while the tests stay queued. Choose **Release** when you want the queue to move again.

Only work submitted through Bouncer participates in the queue.

| | |
|---|---|
| ![idle](docs/img/bar-idle.png) | idle: nothing running |
| ![busy](docs/img/bar-busy.png) | 3 jobs running, 2 queued |
| ![long wait](docs/img/bar-long-wait.png) | urgent colour: a queued job has waited too long |
| ![held](docs/img/bar-held.png) | urgent colour and a lock: a machine is on hold |
| ![paused](docs/img/bar-paused.png) | urgent colour and a gamepad: a machine is paused for a game |
| ![unreachable](docs/img/bar-unreachable.png) | urgent colour and a disconnected server: a machine is unreachable |
| ![down](docs/img/bar-down.png) | dimmed: the daemon is not running |

## What it shows

**Bar widget**: a server icon with compact `running·queued` counts (idle displays only the clean server icon; the queued
count appears only when something is queued). Every urgent state differs by both icon shape and colour: a disconnected
server when a machine is unreachable, a lock when held, a gamepad when paused for a game, and a clock alert when a
queued job has waited longer than ten minutes. It is dimmed with a slashed server icon when `bouncer status --json`
fails. Hovering shows one line per machine (free memory, running, queued, hold/pause state) plus active model lanes when
in use.

| Click | Action |
|---|---|
| left | open or close the popup |
| middle | open the dashboard (`bouncer gui`) |
| right | refresh now |

**Popup**: header with a live status pill, active model lanes (`claude`, `codex`), refresh button, and **Dashboard**
(`bouncer gui`). Each machine is a card with a status indicator, CPU allocation (and load tooltip), a stacked memory bar
(leased, other/unmanaged, free) with colour-dot legend, GPU utilisation and VRAM micro-bars, hold/pause/offline notices,
and **Hold** / **Release** controls (the Hold form asks for an optional reason and includes a **Pause running jobs**
toggle). Below that, interactive cards list running jobs (machine pill, elapsed time, memory progress bar, and a
two-click **Stop** confirmation) and queued jobs (machine pill, ETA or wait duration, wrapped wait reason with full-text
tooltip, and a two-click **Cancel** confirmation).

![popup](docs/img/popup-busy.png)

More states: [held](docs/img/popup-held.png) · [paused for a game](docs/img/popup-paused.png) ·
[hold form](docs/img/popup-hold-form.png) · [unreachable node](docs/img/popup-unreachable.png) ·
[daemon down](docs/img/popup-down.png) · [idle](docs/img/popup-idle.png)

## Requirements

- Omarchy with the shell plugin system (`omarchy plugin ...`).
- Bouncer with the `bouncer` command on the shell's `PATH` (or set the widget's `command`, below). The plugin uses
  `bouncer status --json`, `bouncer gui`, `bouncer hold <machine> [--no-pause] --reason=<text>`, `bouncer release <machine>`,
  and `bouncer cancel <id> [--stop]`.

## Install

If you already have Bouncer, check that `bouncer status --json` works in your shell.
For a fresh install, get the separate `bouncer` repository from the same GitHub owner.
From the root of that checkout, use Python 3.11+ and [uv](https://docs.astral.sh/uv/).

```bash
uv tool install .
bouncer init
bouncer service install
bouncer doctor
```

Once the broker is running, clone or download this plugin and run the installer from its root directory.

```bash
./install.sh --enable     # copy into ~/.config/omarchy/plugins and put it on the bar
```

Without `--enable` the plugin is installed and the script prints how to add it
(`omarchy plugin enable dev.bouncer.status`, or `omarchy bar put dev.bouncer.status --section right`).
`./install.sh --link` symlinks instead of copying, for working on the plugin. `./uninstall.sh` takes it off the bar
and removes it.

## Options

Set per widget with `omarchy bar set dev.bouncer.status <key> <value>` (or in the widget's entry in `shell.json`):

| Key | Default | Meaning |
|---|---|---|
| `command` | `bouncer` | The CLI to run: a name on PATH or an absolute path. |
| `pollSeconds` | `15` | Refresh interval while the popup is closed (3 to 300). |
| `openPollSeconds` | `5` | Refresh interval while the popup is open (2 to 300). |
| `longWaitMinutes` | `10` | A queued job waiting this long turns the widget urgent; `0` turns that off. |

Shell key bindings can use the standard `omarchy-shell shell toggle dev.bouncer.status` to open the popup.

## Behaviour and safety

- All bar instances across monitors share a single `BouncerStore` poller, so a multi-monitor setup spawns only one
  `bouncer status --json` process per interval under `timeout 4` (output cut at 1 MiB, never overlapping). Opening the
  popup on any monitor speeds up polling to `openPollSeconds`.
- Everything the CLI prints is untrusted: strings are length-limited and stripped of control and bidi characters,
  lists and machine counts are capped, missing or mistyped fields fall back to defaults, and all text is drawn as plain
  text (no rich-text sinks, including tooltips).
- Actions pass arguments as an argv list, never through a shell string, and only for validated machine names and lease
  IDs that cannot be mistaken for an option. Stopping a running job or cancelling a queued lease requires a two-click
  confirmation that resets after four seconds.
- Strings follow the Omarchy language setting; catalogs for every Omarchy language are in
  `plugin/dev.bouncer.status/i18n/`.

## Developing without a Bouncer daemon

`dev/bouncer` is a fake CLI that prints fixtures from `dev/fixtures/` (`idle`, `busy`, `long-wait`, `held`, `paused`,
`unreachable`; `down` and `slow` are simulated). Choose one with `BOUNCER_FIXTURE=held` or `echo held > dev/.fixture`.
Hold, release and gui calls are appended to `dev/.calls.log`.

```bash
dev/check.sh                          # validate, catalogs, model tests (no display needed)
dev/look.sh held                      # bar widget screenshot for a fixture (docs/img/bar-held.png)
dev/look-popup.sh held                # popup screenshot (docs/img/popup-held.png)
LOOK_CALL='root.widget.hold("workstation", "demo")' dev/look-popup.sh busy /tmp/x.png   # drive an action
./install.sh --link --enable && omarchy bar set dev.bouncer.status command "$PWD/dev/bouncer"
```

The screenshots use `omarchy agent look plugin`; the popup is a separate window, so `dev/look-popup.sh` opens a small
floating preview window for a few seconds and captures its surface.

## Licence

MIT, see [LICENSE](LICENSE).
