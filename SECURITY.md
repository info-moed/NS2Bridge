# Security policy

## Reporting a vulnerability

Please **don't open a public issue**. Report it privately through GitHub:
[**Report a vulnerability**](https://github.com/info-moed/NS2Bridge/security/advisories/new). Include the version,
macOS version, steps to reproduce, and what an attacker could do. You'll get a reply as soon as the maintainer
can, and credit in the release notes if you want it.

## Supported versions

Only the latest release gets fixes. Update from the
[Releases page](https://github.com/info-moed/NS2Bridge/releases/latest).

## What's in scope

NS2 Bridge runs locally and has no accounts or telemetry. The parts that matter for security:

| Area | What to look at |
|---|---|
| **Game helper** (`Hooks/ns2rumble.c`) | Loaded into games launched from NS2 Bridge (`DYLD_INSERT_LIBRARIES`) or installed into a game's SDL library. Parses packets from the loopback stream. |
| **Game installer** (`Sources/NS2Kit/GameInstaller.swift`, `MachOPatcher.swift`) | Modifies and re-signs a game's SDL library (with a backup) when the user asks. If macOS would refuse the changed library, the game's main program is re-signed too, without the hardened runtime; removing the helper restores it. |
| **Switch games** (`Sources/NS2Kit/SwitchGames.swift`) | Edits a marked block in each Switch game's settings file (`env.txt`), which loads a copy of the helper into the game. |
| **Loopback sockets** | `127.0.0.1:26761` (rumble and driver reports from games; controller state back to each game's helper on a port the helper picks: Bluetooth controllers for SDL games, every controller for Switch games) and `127.0.0.1:26760` (DSU server for emulators). Not reachable from other computers, but any program on the Mac can talk to them. |
| **The game's sound** (`Sources/NS2Kit/GameSound.swift`) | Opt-in. Listens to the running games of the Games list, and to processes whose helper reports to port 26761, and turns their sound into vibration in memory; stores and sends nothing. A program on the Mac could name another app's process there: that app's sound would then move the controller, nothing more. |
| **Force-feedback plug-in** (`Hooks/NS2FF/`) | Registered on connected controllers; loaded into games by macOS. |
| **Login agent** (`~/Library/LaunchAgents/local.ns2bridge.sdl-env.plist`) | Re-applies SDL environment settings at login. |
| **Update check** (`Sources/NS2Kit/UpdateCheck.swift`) | Opt-in HTTPS request to GitHub's Releases API; parses the reply; never downloads or runs anything. |

Out of scope: the controllers' own firmware, and games or emulators themselves.
