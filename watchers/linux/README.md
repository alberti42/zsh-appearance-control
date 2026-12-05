# zac-watch-linux

[![tests Linux](https://img.shields.io/github/actions/workflow/status/alberti42/zsh-appearance-control/tests-linux.yml?branch=main&label=tests%20Linux&logo=linux)](https://github.com/alberti42/zsh-appearance-control/actions/workflows/tests-linux.yml)

A systemd **user** service that watches the desktop's light/dark preference. It
is the Linux counterpart of `watchers/macos/zac-watch-macos`. When the
appearance changes, it runs the dispatcher with the new value:

```
appearance-dispatch dispatch <0|1>
```

Everything else (`ZAC_IO_CMD`, the ground truth file, the `USR1` signals) is the
dispatcher's job.

Unlike the macOS watcher this is a zsh script, not a compiled binary: there is
nothing to build, nothing to sign, and no per-architecture artifact.

## Requirements

- A desktop that reports a colour-scheme preference:
  - **GNOME 42 or newer** — Ubuntu 22.04 and later, Fedora 36 and later; or
  - any desktop whose **`xdg-desktop-portal`** implements
    `org.freedesktop.appearance` (KDE Plasma 5.24+, and others).
- A **session D-Bus** — that is, a graphical session. The watcher refuses to
  start without one instead of running blind.
- `systemd --user`, and `zsh` (which you have, this being a zsh plugin).
- `gdbus` (package `libglib2.0-bin` on Debian/Ubuntu) for the portal backend, or
  `gsettings` (same package) for the GNOME backend.

Older desktops with no dark-mode preference are **not supported**: there is no
signal to watch.

## Backends

Auto-detected, in this order. Force one with `ZAC_WATCH_BACKEND`.

| Backend | Trigger | Value read from |
|---|---|---|
| `portal` (preferred) | `gdbus monitor` on `org.freedesktop.portal.Settings.SettingChanged` | `Settings.ReadOne('org.freedesktop.appearance', 'color-scheme')`, falling back to `Read` |
| `gsettings` | `gsettings monitor org.gnome.desktop.interface color-scheme` | `gsettings get …` |
| `custom` | `$ZAC_WATCH_MONITOR_CMD` | `$ZAC_WATCH_READ_CMD` |

The portal comes first because it is the cross-desktop interface — the same one
browsers use for `prefers-color-scheme` — and it answers on GNOME too.

Values follow the plugin's existing GNOME mapping exactly
(`src/platform/linux-gnome.zsh`): dark is `prefer-dark` (portal `1`), and
everything else — `default`, `prefer-light`, portal `0` (no preference) and `2` —
is light. Two different answers to "is it dark" would be a second ground truth.

**The signal is only a trigger.** The value is always re-read afterwards, exactly
as on macOS: a desktop may emit several signals per change, and Ubuntu's accent
colour changes touch neighbouring keys. Triggers are coalesced
(`ZAC_WATCH_DEBOUNCE_MS`, default 200 ms), so a burst yields one dispatch.

## Which launcher: systemd or XDG autostart?

`make watcher-install` asks your session this question and installs the matching
launcher, so you do not have to choose:

```zsh
systemctl --user is-active graphical-session.target
```

Override the choice with `LINUX_LAUNCHER=systemd` or `LINUX_LAUNCHER=autostart`,
or call the explicit targets (`watcher-linux-install`,
`watcher-linux-autostart-install`).

| Answer | Use | Why |
|---|---|---|
| `active` | the **systemd** unit (`make watcher-linux-install`) | the session is integrated with `systemd --user`: one bus, supervision, journal, restart-on-failure |
| `inactive` | the **autostart** entry (`make watcher-linux-autostart-install`) | nothing would ever start the unit, and the session has its own D-Bus |

A plain local GNOME or KDE login gives `active`. An **NX/NoMachine, xrdp or VNC**
session usually gives `inactive`, and there it also runs its **own D-Bus daemon**
(socket in `/tmp`, not `/run/user/$UID/bus`). Two consequences, both of which look
like "the watcher is broken":

- `WantedBy=graphical-session.target` never fires, so the unit does not start at
  login even though `systemctl --user enable` succeeded;
- a unit that *is* started talks to the systemd bus, not the session bus, so it
  reads the right value at startup and is never told about a change.

The autostart entry avoids both: the session launches it, so it inherits that
session's bus and `DISPLAY` by construction, and it is re-launched per session —
which matters because the `/tmp` socket path changes with every login.

Verified on Ubuntu GNOME reached over NoMachine: after a reboot and a fresh
login, the watcher runs and follows the theme with no manual step.

If you would rather keep systemd on such a session, you must hand it the address
after every login:

```zsh
systemctl --user import-environment DBUS_SESSION_BUS_ADDRESS DISPLAY XAUTHORITY
systemctl --user restart zac-watch-linux.service
```

(`dbus-update-activation-environment --systemd` does *not* work there: it reaches
systemd through the session bus, where systemd is not listening — the error is
`Method "SetEnvironment" … doesn't exist`.)

The watcher checks this at startup and warns when the desktop's bus differs from
its own, so the failure announces itself in the log rather than being silent.

## Install

From the repository root:

```zsh
make watcher-linux-install \
  IO_CMD=$HOME/path/to/your/io-script          # optional
```

That copies the script to `~/.local/bin/zac-watch-linux`, writes
`~/.config/systemd/user/zac-watch-linux.service`, reloads the user daemon and
enables the service now.

```zsh
make watcher-linux-status        # systemctl --user status
make watcher-linux-uninstall     # disable and remove
journalctl --user -u zac-watch-linux -f
```

Or, for a session that is not systemd-integrated (see above):

```zsh
make watcher-linux-autostart-install \
  IO_CMD=$HOME/path/to/your/io-script
make watcher-linux-autostart-uninstall
```

The autostart entry writes `~/.config/autostart/zac-watch-linux.desktop` and
takes effect at the next login; its output goes to the session error log
(`~/.xsession-errors` on X11), so debug by running the watcher in the foreground.
Do not install both launchers at once.

Overrides, same names as the macOS target:

| Variable | Default | Meaning |
|---|---|---|
| `PREFIX` | `~/.local` | script goes to `$PREFIX/bin/zac-watch-linux` |
| `DISPATCH_BIN` | `$(CURDIR)/bin/appearance-dispatch` | dispatcher path baked into the unit |
| `IO_CMD` | empty | your `ZAC_IO_CMD` script |
| `AGENT_PATH` | `~/.local/bin` + system dirs | `PATH` for the service |

### By hand

Download [`zac-watch-linux.zip`](https://github.com/alberti42/zsh-appearance-control/releases/latest/download/zac-watch-linux.zip) from the
latest release and unzip it. In the zip, `zac-watch-linux.service.in` sits next to the script, not in
`systemd/`.

```zsh
install -m 755 zac-watch-linux ~/.local/bin/
sed -e 's|@WATCHER_BIN@|'"$HOME"'/.local/bin/zac-watch-linux|' \
    -e 's|@DISPATCH_BIN@|/path/to/bin/appearance-dispatch|' \
    -e 's|@IO_CMD@||' -e 's|@PATH@|'"$PATH"'|' \
    systemd/zac-watch-linux.service.in \
  > ~/.config/systemd/user/zac-watch-linux.service
systemctl --user daemon-reload
systemctl --user enable --now zac-watch-linux.service
```

## Environment

The watcher reads only these:

| Variable | Default | Meaning |
|---|---|---|
| `ZAC_DISPATCH` | looked up in `PATH` | absolute path to `bin/appearance-dispatch`. **Required** in the unit. |
| `ZAC_WATCH_BACKEND` | `auto` | `portal`, `gsettings`, `custom` |
| `ZAC_WATCH_DEBOUNCE_MS` | `200` | coalescing window |
| `ZAC_WATCH_RETRY_MS` | `3000` | delay before the single retry of a failed dispatch; `0` disables it |
| `ZAC_WATCH_MONITOR_CMD` | — | custom backend: prints one line per change, never exits |
| `ZAC_WATCH_READ_CMD` | — | custom backend: prints `1` or `0` |
| `ZAC_WATCH_PORTAL_TIMEOUT_MS` | `3000` | timeout of a portal call, rounded up to whole seconds because `gdbus` takes seconds. `gdbus` waits 25 s by default, which makes the fallback to `gsettings` look like a hang at login |
| `ZAC_WATCH_DETECT_TRIES` | `5` | detection passes before giving up |
| `ZAC_WATCH_DETECT_WAIT_S` | `3` | wait between detection passes |

Everything else is inherited by the dispatcher unchanged. Set `ZAC_IO_CMD`,
`ZAC_CACHE_DIR` and `PATH` in the unit, not on the watcher's command line.

### `ZAC_CACHE_DIR`

The cache directory is a plugin setting, and there is only one place to set it:
export it where you configure the plugin.

```zsh
export ZAC_CACHE_DIR=/run/user/$UID/zac
```

The watcher runs outside your shell, so it cannot see that export — but `make`
can. The install targets read `ZAC_CACHE_DIR` from the environment they are run
from and write it into the launcher, so running `make …-install` from a shell
where the variable is set is enough. Leave it unset and every side falls back to
the same default (`$XDG_CACHE_HOME/zac`, else `~/.cache/zac`).

## Restart semantics

`gdbus monitor` and `gsettings monitor` die when the session bus or the portal
restarts. The watcher does not try to be clever about that: it logs, exits
non-zero, and lets systemd restart it (`Restart=always`, `RestartSec=5`). The
unit also carries `StartLimitBurst=5` per minute so a broken setup stops rather
than spins.

A failed dispatch (non-zero `ZAC_IO_CMD`) still writes the cache file and
signals the shells, but removes `io.last_applied`, so the next dispatch runs
`ZAC_IO_CMD` again. The watcher retries **once** after `ZAC_WATCH_RETRY_MS`; a
loop would hammer a broken script. The retry helps only when the failure clears
up within that delay.

## Debugging

```zsh
./zac-watch-linux --print     # 1 = dark, 0 = light, exits
./zac-watch-linux --once      # dispatch the current appearance once
ZAC_WATCH_BACKEND=gsettings ZAC_DISPATCH=/path/to/appearance-dispatch \
  ./zac-watch-linux           # run in the foreground

journalctl --user -u zac-watch-linux -n 50 --no-pager
```

Lines you may find in the log (`journalctl --user -u zac-watch-linux`), and what
they mean:

- The log says:

  ```
  zac-watch-linux: no session D-Bus (DBUS_SESSION_BUS_ADDRESS is unset).
  This watcher must run inside the graphical session: bind the unit to
  graphical-session.target, not default.target.
  ```

  The service was started outside the graphical session. Check
  `systemctl --user show-environment | grep DBUS`, and that the unit is wanted
  by `graphical-session.target`.
- The log says:

  ```
  zac-watch-linux: no usable backend (asked for: auto).
  Needs the xdg-desktop-portal org.freedesktop.appearance setting, or GNOME 42+
  with org.gnome.desktop.interface color-scheme. Is DBUS_SESSION_BUS_ADDRESS set?
  ```

  Neither xdg-desktop-portal nor `gsettings` gave the colour scheme. Ask them by
  hand:

  ```zsh
  gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop --method org.freedesktop.portal.Settings.ReadOne org.freedesktop.appearance color-scheme
  gsettings get org.gnome.desktop.interface color-scheme
  ```
- The log says:

  ```
  zac-watch-linux: change: already dark, skipped
  ```

  The desktop reported a change, but the colour scheme is the same as before.
  This is normal: changing the accent colour or the theme also touches these
  settings.
- The log says:

  ```
  zac-watch-linux: xdg-desktop-portal did not answer, so the colour scheme is read from gsettings instead
  ```

  On GNOME nothing is wrong: `gsettings` gives the same colour scheme as
  xdg-desktop-portal. The watcher asks xdg-desktop-portal first because it
  works on every desktop, and the portal may not be running yet when the
  watcher starts. To make the watcher wait for the portal instead, set
  `ZAC_WATCH_BACKEND=portal`; it then retries `ZAC_WATCH_DETECT_TRIES` times.
- The log says:

  ```
  zac-watch-linux: no backend yet (attempt 1/5); waiting 3s
  ```

  The session is still starting. The watcher tries again instead of exiting, so
  a slow login does not use up the unit's start limit.
- The log says:

  ```
  appearance-dispatch: ZAC_IO_CMD failed; it runs again on the next dispatch
  zac-watch-linux: change: dispatcher failed
  ```

  **Your** io script failed, not the watcher. The dispatcher still writes the
  cache file and signals the shells, and runs the io script again on the next
  dispatch. A script shared with macOS
  often needs guards on Linux: check that every file it rewrites exists on
  this host.

The `custom` backend is also the test harness: point it at a script that prints
a line per change and another that prints the state, and the whole loop can be
exercised without a desktop.

## When a change is not noticed

The startup dispatch works but toggling the theme does nothing? Those are two
different code paths: reading the value goes through dconf, which reads its
database file directly and needs no bus, while *notifications* only arrive over
the session D-Bus. A watcher can therefore read correctly and still never be
told about a change.

Run it in the foreground with the same backend the service chose, and with the
raw monitor stream shown:

```zsh
ZAC_WATCH_BACKEND=gsettings ZAC_WATCH_VERBOSE=1 \
ZAC_DISPATCH=/path/to/bin/appearance-dispatch ZAC_CACHE_DIR=/tmp/zac-t \
  ./zac-watch-linux
```

| What you see when toggling | Meaning |
|---|---|
| no `monitor:` line at all | the monitor is not delivering; try `ZAC_WATCH_BACKEND=portal` |
| `monitor:` lines but no `change:` | the line was not recognised as a trigger (report it) |
| works here, not as a service | the service inherited a different session bus |

For the last case, compare the two:

```zsh
tr '\0' '\n' < /proc/$(systemctl --user show -p MainPID --value zac-watch-linux)/environ \
  | grep -E 'DBUS|XDG_RUNTIME'
echo "$DBUS_SESSION_BUS_ADDRESS"
systemctl --user is-active graphical-session.target
```

Forcing the portal backend in the unit is the usual answer, because the portal is
D-Bus activated and reachable as soon as the session is up:

```ini
Environment=ZAC_WATCH_BACKEND=portal
```

## An app stays light in dark mode

The watcher reads the colour scheme and changes nothing on the desktop. An app
that ignores the colour scheme does not follow it. Sublime Merge is one: on
GNOME it decides light or dark from the GTK3 theme name
(`org.gnome.desktop.interface gtk-theme`), and GNOME's dark mode does not change
that name.

The theme name is a choice that belongs in your io script
([`ZAC_IO_CMD`](../../README.md#config-files-the-io-script)). Set it there, and
skip the step outside GNOME:

```zsh
if [[ $OSTYPE == linux* && :${(L)XDG_CURRENT_DESKTOP}: == *:gnome:* ]] \
   && (( $+commands[gsettings] )); then
  if (( is_dark )); then gtk_theme=Adwaita-dark; else gtk_theme=Adwaita; fi
  gsettings set org.gnome.desktop.interface gtk-theme "$gtk_theme" || exit 1
fi
```

`XDG_CURRENT_DESKTOP` is a colon-separated list (Ubuntu sets `ubuntu:GNOME`),
hence the colons in the pattern. The watcher service has this variable when it
runs in the graphical session.

Some distributions (Fedora, for one) ship no GTK3 theme called `Adwaita-dark`.
GTK3 apps then keep drawing light Adwaita, but Sublime Merge still switches to
dark: it picks dark for any name that ends in `-dark` (`Foo-dark` gives dark,
`Foo` gives light), whether or not the theme is installed.

Changing `gtk-theme` also emits a settings signal, so the log may show
`change: already dark, skipped`. That is the case described under
[Debugging](#debugging).
