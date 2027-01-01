---
title: Troubleshooting
parent: Reference
nav_order: 2
---

# Troubleshooting

Still stuck? Ask in [Discussions](https://github.com/info-moed/NS2Bridge/discussions) or open a
[bug report](https://github.com/info-moed/NS2Bridge/issues/new/choose) with a diagnostics report attached
(menu bar → Help → **Export Diagnostics Report…**).

## Installing and launching

| Symptom | Cause | Fix |
|---|---|---|
| "NS2 Bridge could not be verified" | It's not signed with a paid Apple Developer ID. | System Settings → Privacy & Security → **Open Anyway**. Once per version. |
| macOS asks for permissions again after an update | Expected with ad-hoc signing: each version is a new identity to macOS. | Approve again. |
| The welcome tour appears again | Every new installation shows it. | Close it, or use it to check your settings. |

## Connecting

| Symptom | Cause | Fix |
|---|---|---|
| The controller charges but never connects | A charge-only USB-C cable. | Use a **data** cable; try another port. |
| "…exclusive access" when connecting | Another app holds the controller, often a browser tab using WebUSB. | Close it, then click **Reconnect** in the Diagnostics tab (visible with **Setup → Advanced tools** on), or plug the controller in again. |
| Switch 2 controller won't connect over Bluetooth | Not in sync mode, or another device grabbed it. | Unplug the cable, click **Wireless → Connect wirelessly**, then hold the small SYNC button until the lights sweep. |
| It disconnected after sleeping | NS2 Bridge doesn't do Nintendo's pairing. | Hold SYNC again (after **Turn off**, click **Wireless → Connect wirelessly** first). |
| Bluetooth feels slow | Speed set to Standard, or this Mac's chip refused 7.5 ms. | Wireless → Speed → **Fastest**; check the [Latency Test](../guide/latency.md). An orange note says if it fell back to Fast. |

## Games

| Symptom | Cause | Fix |
|---|---|---|
| No input in a game | SDL doesn't know the controller yet. | Turn on **Setup → Let SDL games and emulators use this controller**, then quit and reopen the game. |
| No controller in a game over Bluetooth | Games only see Bluetooth controllers through the helper. | Launch the game from the **Games** tab, or install the helper into it. Needs SDL 2.24 or later. |
| N64 input goes haywire in a game | The game switched SDL's N64 driver off. | Launch it from **Games** (or install the helper). The Games row warns when this happens. |
| Sticks don't reach the edge | The game reads the controller through SDL's generic driver. | Launch from **Games** or update the helper; [calibrate the sticks](../guide/calibration.md); check the game's own sensitivity and deadzone. |
| No rumble | The game runs without the helper, or its rumble is off. | Start it with **Games → Play with rumble**; check the game's own rumble setting. |
| **Feel the game's sound** does nothing | The game isn't in the Games tab, or macOS doesn't let NS2 Bridge listen: it then delivers silence without a message. | Add the game in **Games**. Allow NS2 Bridge in System Settings → Privacy & Security → Screen & System Audio Recording, if needed again after an update. |
| "Update helper in game" | NS2 Bridge has a newer helper than the copy installed in the game. | Click it (the game must be closed). |
| "Not supported — macOS blocks launch-time helpers…" | The game's protection doesn't let a helper load at launch, and there is no SDL library in the game to install one into. | None yet: the game plays without rumble. |
| No gyro in a game over Bluetooth | The game uses SDL2, which has no virtual motion sensors. | Use USB with an emulator over DSU, or a game built on SDL3. |

## Switch games

| Symptom | Cause | Fix |
|---|---|---|
| A Switch game sees no controller | NS2 Bridge isn't running, the game is switched off in **Games**, or the game was already open when you turned it on. | Open NS2 Bridge, check the game's switch, then quit and reopen the game. |
| The game isn't in the Games tab | It isn't in /Applications or ~/Applications. | **Games → Add game…** and pick it. |
| Two controllers control the same player | The game reads another controller (DualSense, Xbox) itself and makes it player 1. | Give NS2 Bridge's controllers the player numbers from 2 up. |
| A second DualSense or Xbox pad stops working | Next to NS2 Bridge's controllers, the game keeps only one controller it reads itself. | Use one kind at a time. |
| No gyro | Motion is **Off**. | Motion tab (visible with **Setup → Advanced tools** on) → **Automatic** (on while a Switch game runs) or **Always on**. |

## Emulators

| Symptom | Cause | Fix |
|---|---|---|
| Emulator sees no DSU controller | DSU server off, wrong address, or wrong slot. | Motion tab (visible with **Setup → Advanced tools** on): server on, `127.0.0.1:26760`; Player 1 = slot 1 (index 0). |
| No gyro | Motion is Off, or the controller isn't a Switch 2 Pro. | Motion tab (see above) → **Automatic** or **Always on**. |
| Aim drifts slowly | Gyro offset. | Motion tab (see above) → **Calibrate gyro** with the controller still on a table. |
| Games reading the Pro over USB stop responding while an emulator uses gyro | Motion reports aren't described to macOS. | Expected in **Always on**; use **Automatic**. |

## Starting over

**Setup → Reset NS2 Bridge…** removes everything NS2 Bridge set up and relaunches fresh.
See [Settings and files](settings-and-files.md) for exactly what it removes.
