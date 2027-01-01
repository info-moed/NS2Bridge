---
title: Install and uninstall
parent: User guide
nav_order: 14
---

# Installing NS2 Bridge

## Requirements

- macOS 15 (Sequoia) or newer. Developed and tested on macOS 27 with Apple Silicon; the build is universal,
  but it has not been tried on an Intel Mac.
- One or more of: **Nintendo Switch 2 Pro Controller**, **Nintendo Switch 2 NSO GameCube Controller**,
  **Nintendo Switch Online N64 Controller**.
- A **USB-C data cable**. Charge-only cables don't work: the controller charges but never appears.

## Option A: install the release zip

1. Download `NS2Bridge-<version>-macOS.zip` from the [GitHub Releases page](https://github.com/info-moed/NS2Bridge/releases). Optionally, check it against the
   published SHA-256:
   ```bash
   shasum -a 256 NS2Bridge-*-macOS.zip
   ```
2. Double-click the zip, then drag **NS2 Bridge.app** into **Applications**.
3. **First launch (one time only).** NS2 Bridge isn't signed with a paid Apple Developer ID, so macOS
   blocks the first launch:
   1. Open NS2 Bridge. macOS says it "could not verify" the app. Click **Done**.
   2. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to
      "NS2 Bridge was blocked".
   3. Confirm with your password or Touch ID, then click **Open**.

   Or, in Terminal:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/NS2 Bridge.app"
   ```
4. Plug in a controller. A colored pill appears in the menu bar (e.g. **GC** in blue for player 1) and
   the window shows the controller with a green dot.
5. Recommended: **Setup → Let SDL games and emulators use this controller** (a small login item sets it again each
   time you log in), and **Setup → Open NS2 Bridge at login**.

### Permissions macOS may ask for

| Prompt | Why | Where to change it later |
|---|---|---|
| Bluetooth | Wireless Switch 2 Pro / GameCube | System Settings → Privacy & Security → Bluetooth |
| Notifications | Optional battery charge alert | System Settings → Notifications |
| System Audio Recording | Optional *Feel the game's sound* (Haptics) | System Settings → Privacy & Security → Screen & System Audio Recording |
| App Management | Only when you install the helper into a game | System Settings → Privacy & Security → App Management |

Because the app is ad-hoc signed, macOS may ask again after you install a newer build.

### With Homebrew

```bash
brew install --cask info-moed/tap/ns2bridge
```

The cask follows each release automatically. The first launch still needs **Open Anyway** (step 3 above).
`brew upgrade --cask ns2bridge` updates it; `brew uninstall --zap ns2bridge` removes it with its settings (use
**Setup → Reset NS2 Bridge…** first if you installed the helper into games, so their original files are restored).

## Option B: build from source

You need Xcode 16 or newer. (Apple's command-line tools alone aren't enough: they come without XCTest and a part of
SwiftUI.)

```bash
git clone https://github.com/info-moed/NS2Bridge.git
cd NS2Bridge
./scripts/build-app.sh            # → build/NS2 Bridge.app
open "build/NS2 Bridge.app"
```

Full release build from scratch (clean → tests → app → zip + checksum):

```bash
./scripts/package.sh              # → dist/NS2Bridge-<version>-macOS.zip + .sha256
```

No Apple Developer account is needed at any step.

## Uninstalling

**Easiest:** in NS2 Bridge, **Setup → Reset NS2 Bridge…** removes the helper from every game (restoring the
original files), its block and helper copy from every Switch game's settings, the game settings, the login items, and
all settings and data. Then quit NS2 Bridge and delete **NS2 Bridge.app**. A later install starts fresh, with the
welcome guide. If a game can't be restored (its drive isn't connected, for example), NS2 Bridge says so and keeps
that game's backup. It also keeps the backup of a game that was updated since, which no longer needs restoring.

By hand:

1. In NS2 Bridge, **Games**: for every game with the helper installed, click **Remove helper from game**.
   This restores the game's original files from the backup. For each **SWITCH** game, turn its switch off.
   (If NS2 Bridge is already gone: in `~/Library/Application Support/nxnative/<title ID>/`, delete the lines from
   `# >>> NS2 Bridge` to `# <<< NS2 Bridge` in `env.txt`, and `ns2rumble.dylib`. Left there, they do no harm.)
2. Quit NS2 Bridge (menu bar → Quit). Its force-feedback plug-in is detached from the controllers.
3. Delete **NS2 Bridge.app** from Applications.
4. Optional clean-up (macOS keeps an app's settings after it's deleted):
   ```bash
   defaults delete local.ns2bridge                                  # settings, profiles, calibration
   rm -rf ~/Library/Application\ Support/NS2Bridge                   # battery history, game settings, backups
   launchctl unsetenv SDL_JOYSTICK_MFI; launchctl unsetenv SDL_GAMECONTROLLERCONFIG
   launchctl unsetenv SDL_JOYSTICK_HIDAPI_NINTENDO_CLASSIC
   rm -f ~/Library/LaunchAgents/local.ns2bridge.sdl-env.plist       # login item that restores those settings
   ```
   (Turning **Setup → Let SDL games…** off before quitting does the last three lines for you.)
   The `launchctl` lines only matter until you log out.
   Remove the backups folder **after** step 1, not before.
