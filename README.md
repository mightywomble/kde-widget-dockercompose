# Plasma 6 – Docker Compose Monitor

## Exec summary
This is a KDE Plasma 6 panel widget (systray/panel applet) to monitor and control Docker Compose projects.
It lets you register one or more `docker-compose.yml` / `compose.yaml` files and then:
- Shows project status (running/stopped/no containers)
- Lists containers and their state
- Provides actions: Up (Start), Stop, Down, Logs

The widget runs `docker compose …` via Plasma’s executable data engine (shell commands).

![Widget screenshot](images/Screenshot_20260510_191754-1.png)

## Install instructions
This repo contains a Plasma applet package with id `local.plasma6.dockercompose`.

From the repo root:
- Install (fresh):
  - `kpackagetool6 -t Plasma/Applet -i package`
- Upgrade (after edits):
  - `kpackagetool6 -t Plasma/Applet -u package`
- Remove:
  - `kpackagetool6 -t Plasma/Applet -r local.plasma6.dockercompose`

After install/upgrade, restart plasmashell so QML reloads:
- `kquitapp6 plasmashell; and kstart plasmashell`

Then add the widget to your panel/system tray.

## Required software / settings
- KDE Plasma 6
- `kpackagetool6` (usually provided by Plasma/KF6 packaging)
- Docker Engine
- Docker Compose v2 (the `docker compose` subcommand)

Permissions:
- Your user must be able to run `docker` without interactive prompts.
  - Typically: ensure your user is in the `docker` group, then log out/in.

Widget settings:
- The widget defaults to running `docker`. If your system needs a full path or wrapper, set it in the widget configuration under “Docker binary”.

## Troubleshooting
### Widget doesn’t update / always shows “Checking…” or “No containers”
- Verify you can run the same commands in a terminal in the compose directory:
  - `docker compose ps -q`
  - `docker compose ps -aq`
  - `docker compose ps --format '{{.Name}}:{{.State}}'`
- Check plasmashell logs for errors:
  - `journalctl --user -b --no-pager | grep -iE 'local\.plasma6\.dockercompose|dockercompose:' | tail -200`

### Commands work in terminal but not in the widget
Plasma’s executable data engine may have a different environment (PATH, locale).
- Set an explicit “Docker binary” in the widget config (e.g. `/usr/bin/docker`).

### Popups appearing off-screen
Most interactions were moved inline in the widget UI to avoid off-screen dialogs.
If you still see off-screen behavior, restarting plasmashell usually reloads geometry/state:
- `kquitapp6 plasmashell; and kstart plasmashell`

### I edited code but nothing changed
Make sure you installed the applet to the plasmoids location using the correct package type:
- Install/upgrade with `kpackagetool6 -t Plasma/Applet …`
- The installed files live at:
  - `~/.local/share/plasma/plasmoids/local.plasma6.dockercompose/`

### Clean reinstall
If you suspect a stale install:
- `kpackagetool6 -t Plasma/Applet -r local.plasma6.dockercompose`
- `rm -rf ~/.local/share/plasma/plasmoids/local.plasma6.dockercompose`
- `kpackagetool6 -t Plasma/Applet -i package`
