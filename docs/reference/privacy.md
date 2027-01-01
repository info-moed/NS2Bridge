---
title: Privacy
parent: Reference
nav_order: 4
---

# Privacy

**Nothing about you or your controllers leaves your Mac.** NS2 Bridge has no accounts, analytics or telemetry.

## Network

The only sockets are on the loopback interface (`127.0.0.1`), which other computers can't reach:

| Port | Purpose |
|---|---|
| `26761` | Games running NS2 Bridge's helper send rumble requests and driver reports; NS2 Bridge streams controllers back to each game's helper on a port the helper picks: Bluetooth ones to SDL games, every one to Switch games. |
| `26760` | The DSU server that emulators on this Mac read controllers from. |

## Internet

The only internet access is the **update check**: one HTTPS request to GitHub's public Releases API
(`api.github.com/repos/info-moed/NS2Bridge/releases/latest`) asking for the latest version. It happens only when you
click **Check for Updates** or, if you turn on **Setup → Check for updates automatically** (off by default; also
offered in the welcome tour), once a day (every hour while GitHub can't be reached). Updates are never downloaded or
installed by themselves. Help and "Report an Issue" links open in your browser.

## The game's sound

Only if you turn on **Haptics → Feel the game's sound**: while a game from the **Games** tab runs, or another one
with NS2 Bridge's helper, NS2 Bridge listens to that game's sound, not to other apps or the microphone, and turns it into
vibration at once. The sound is never stored or sent.

## What's stored, and where

| What | Where |
|---|---|
| Settings, profiles, calibration, gyro offsets | NS2 Bridge's preferences (`local.ns2bridge`) |
| Battery history | `~/Library/Application Support/NS2Bridge/battery-history.json` |
| Per-game SDL settings, game backups | `~/Library/Application Support/NS2Bridge/games/`, `…/Backups/` |
| Switch games: a marked block in the game's settings, and a copy of the helper | `~/Library/Application Support/nxnative/<title ID>/` |
| Login item for the SDL settings | `~/Library/LaunchAgents/local.ns2bridge.sdl-env.plist` |

To remember each controller, NS2 Bridge reads its serial number (read-only, from the controller's own memory) and
stores only a one-way **fingerprint**. N64 controllers are identified by their Bluetooth address. Full list:
[Settings and files](settings-and-files.md). **Setup → Reset NS2 Bridge…** deletes all of it, except
the backup of a game it didn't restore (one that was updated since, or isn't there).

## Sharing data with others

- **Diagnostics reports** remove your home folder path, serial numbers and Bluetooth addresses, and show you the text
  before saving.
- **Recordings** (`.ns2cap`, Diagnostics tab) hold input reports only: buttons, sticks, triggers, motion and battery,
  no serial number or Bluetooth address. (Recordings made with 1.0.0 can contain an N64 controller's Bluetooth
  address: check them before sharing.)
- **Bluetooth diagnostics** go to the macOS system log on your Mac only; replies carrying the serial number aren't logged.

## The website

This site is hosted by GitHub Pages, under GitHub's
[privacy statement](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement). It has no
analytics or cookies of its own. The [Architecture](../ARCHITECTURE.md) page loads its diagram library (Mermaid) from
the jsDelivr CDN.

## Permissions macOS asks for

**Bluetooth** (wireless controllers), **Notifications** (battery alert, optional), **App Management** (only when
installing the helper into a game) and **System Audio Recording** (only when you turn on *Feel the game's sound*). All
can be revoked in System Settings.

The legal version is [LEGAL.md](https://github.com/info-moed/NS2Bridge/blob/main/LEGAL.md) §6.
