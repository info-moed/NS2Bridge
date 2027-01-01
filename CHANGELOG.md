# Changelog

All notable changes to NS2 Bridge. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and
versions follow [semantic versioning](https://semver.org).

## [1.0.1] - 2026-12-31

### Switch games on the Mac
- **NX2Apple and nxnative games** (Switch games packed as Mac apps on nxnative's engine) get NS2 Bridge's
  controllers: every connected controller is a player, numbered as in NS2 Bridge, over USB or Bluetooth.
- **Native Switch buttons**: the Switch 2 Pro one to one; the NSO N64 and GameCube controllers at the positions they
  report to a Switch.
- **Gyro** from the Switch 2 Pro in the Switch's own frame, and the game's **HD rumble** at its own frequencies (with
  the safety cap); the GameCube and N64 controllers rumble too.
- Found in Applications by themselves and on from the start; one switch per game in the **Games** tab, and one for
  all. Nothing in the game's app changes: NS2 Bridge keeps a marked block in the game's own settings file and a copy
  of its helper next to it. **Reset NS2 Bridge…** removes both, and the games still start if NS2 Bridge is deleted.
- Motion **Automatic** also turns the Pro's motion on while a Switch game runs.
- Tried on real hardware so far: the Switch 2 Pro over USB (buttons, sticks, gyro). Rumble, Bluetooth and the other
  controllers are tested in simulation only.

### Feel the game's sound
- **Haptics → Feel the game's sound** adds vibration made from the game's sound, such as hits and explosions, on top of
  the game's own. It has its own strength, saved per controller, and is off until you turn it on.
- It works in every game in the **Games** tab, however you open it: also in games without rumble, emulators and Switch
  games. NS2 Bridge listens to that game only, while it runs, and keeps nothing. macOS asks for permission. Tested in
  simulation, not yet felt on a real controller.

### Fixed in games
- **The Games tab works on Macs without Apple's developer tools.** Until now every game there said "No SDL rumble
  calls found". Games are checked again at every start, so an updated game is judged by its new version.
- **Installing the helper** is safer: an updated game gets a new backup, a failed install undoes itself, and **Remove**
  and **Reset** never put old files into a newer game or delete a backup they didn't use. Games it can't work for say
  why.
- **Vibration stops** when a game quits or crashes, when NS2 Bridge quits, and when a controller is turned off or gets
  another player number.
- **Buttons:** A/B and X/Y (Pro) and B/X (GameCube) are no longer swapped in games with newer versions of SDL. **GL**
  and **GR** also work over Bluetooth.
- **Stick calibration** reaches every game the helper runs in, also ones that wait for stick events.
- **SDL games without rumble** see Bluetooth controllers too when you start them from the Games tab.
- **Bluetooth controllers** stay in the game when it restarts its controller part, and reach games that wait for
  events. With several controllers of one kind, rumble goes to the right one.

### Fixed for controllers
- NS2 Bridge's own menus, alerts and diagnostics report no longer cut controllers off during a game.
- **Battery:** the right percentage for the Switch 2 Pro and GameCube controllers (a full Pro showed 21%), "full" and
  the charge alert work, and time and charge cycles are no longer counted several times. (Measured on a Pro; the
  GameCube controller uses the same formula.) Your history is kept and counted again. Life tests of these two
  controllers and an N64 calibration came from wrong numbers and are gone: run them again.
- The **charge alert** comes at every charge, and also at 100%. A battery **life test** now needs 30 minutes on
  battery (5 were too few for a real result) and isn't lost when you plug in before you stop it. The time left is no
  longer too long after you unplug a full controller.
- **Motion:** a Pro on USB gets motion also when an emulator asked for it first, **Calibrate gyro** works over
  Bluetooth, and a short hang of the Mac no longer makes the gyro too fast.
- **Bluetooth:** a GameCube controller works after a Pro was connected, player 2 gets its own light, a Joy-Con 2
  nearby doesn't block the search, and Bluetooth that is off is shown as off.
- **Calibration** and tests stop when the controller changes, so nothing is saved to the wrong one. The trigger test
  notices a broken click, gentle vibration is no longer silent on the N64 controller, and the Heartbeat effect plays
  both beats.

### Fixed in the app
- A half-copied game no longer makes NS2 Bridge crash at every start.
- Opening a second copy of NS2 Bridge closes the first one, so they don't fight over settings and ports.
- **Skip** in the welcome tour doesn't turn on opening at login, a new installation doesn't switch to Advanced on its
  second launch, and a failed update check is tried again an hour later.
- Recordings no longer contain an N64 controller's Bluetooth address (check ones made with 1.0.0 before sharing them).
- **Demo mode** no longer changes your battery history or profiles, and its controllers stay out of emulators.
- VoiceOver reads the current battery level in the menu bar.
- Many texts that said the wrong thing, for example how to reconnect each controller.

### Changed
- The game helper is version 10. For games it is installed in, click **Update helper in game**.
- For developers: the Bluetooth research channel and two `ns2probe` commands are gone, `scripts/vpad-check.sh` is now
  `scripts/sdl-check.sh --vpad`, and `scripts/link-test.sh` is new.

## [1.0.0] - 2026-10-03

First release.

### Controllers
- **Switch 2 Pro Controller**, **NSO GameCube controller** and **NSO N64 controller** over USB and Bluetooth:
  plug-and-play input, player numbers and lights, battery, turn off wirelessly.
- **HD Rumble 2** on the Pro (test effects, two-band manual control, strength), rumble for the GameCube and N64.
- **Gyro and accelerometer** on the Pro over USB and Bluetooth, with a live 3D view and gyro calibration.
- **GameCube analog triggers**, with a trigger test and calibration.
- **Stick calibration** and deadzones; **each controller remembers its own profile**.
- **Fast Bluetooth**: a 7.5 ms connection interval (133 reports a second, about 4× macOS's default) with the
  **Speed** setting (Fastest, Fast, Standard).

### Games and emulators
- **SDL games**: rumble, full stick range and the N64 driver guard through NS2 Bridge's helper, launched from the
  **Games** tab or installed into the game (originals backed up, one-click restore).
- **Bluetooth controllers in games**, like Steam Input: the helper presents them as normal gamepads, with rumble and,
  in SDL3 games, gyro.
- **DSU (CemuHook) server** for emulators: buttons, sticks, analog triggers and gyro.
- Rumble through macOS force feedback, Xbox mode, button layout options.

### App
- Menu bar pills per controller; Basic and Advanced modes; welcome tour on every new installation.
- **Startup animation** (pixel art, skippable; off with Reduce Motion or in Setup) and **Demo mode**.
- **Latency Test** for USB and Bluetooth, **Battery** history and alerts, **Diagnostics** with a privacy-scrubbed
  report for bug reports.
- Opt-in **update check**, **What's New** after updates, Help in the menu bar, VoiceOver labels.
- **Reset NS2 Bridge** removes everything it set up.

### Project
- Documentation website with a user guide for every tab, compatibility list, troubleshooting, FAQ and reference.
- Homebrew cask (`brew install --cask info-moed/tap/ns2bridge`), CI, automated releases with a privacy scan.

[1.0.0]: https://github.com/info-moed/NS2Bridge/releases/tag/v1.0.0
[1.0.1]: https://github.com/info-moed/NS2Bridge/releases/tag/v1.0.1
