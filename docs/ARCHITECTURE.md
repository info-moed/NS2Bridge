---
title: Architecture
parent: For developers
nav_order: 3
---

# How NS2 Bridge works

```mermaid
flowchart LR
  subgraph Controllers
    PRO["Switch 2 Pro (USB / BLE)"]
    GC["NSO GameCube (USB / BLE)"]
    N64["NSO N64 (USB / classic BT)"]
  end
  subgraph App["NS2 Bridge.app"]
    VU["VendorUSB: 0x91 commands"]
    HL["HIDLink: IOHIDManager, non-exclusive"]
    BL["BLELink: CoreBluetooth"]
    HUB["ControllerHub: kinds, players, wake-up, battery, rumble routing"]
    HE["HapticsEngine per controller"]
    GRS["GameRumbleServer UDP 127.0.0.1:26761"]
    GS["GameSound: sound to vibration (opt-in)"]
    DSU["DSUServer UDP 127.0.0.1:26760"]
    UI["SwiftUI window + menu bar items"]
  end
  subgraph Game["SDL game"]
    SDL["SDL2 / sdl2-compat / SDL3"]
    H["ns2rumble.dylib (helper)"]
    FF["NS2FF.plugin (force feedback)"]
  end
  PRO & GC -- "vendor interface" --> VU
  PRO & GC & N64 --> HL --> HUB
  PRO & GC --> BL --> HUB
  HUB --> UI
  HUB --> HE --> HL & BL
  HUB --> DSU -- "emulators" --> EMU["Dolphin / Cemu / Ryujinx"]
  SDL --> H -- "rumble, driver reports" --> GRS --> HUB
  GRS -- "Bluetooth controllers (NS2V)" --> H -- "virtual gamepads" --> SDL
  SDL --> FF -- "rumble" --> GRS
  SDL -- "sound" --> GS --> HUB
```

## Controllers

`ControllerKind` (`Sources/NS2Kit/ControllerHub.swift`) describes each supported controller: product ID,
names, sticks, buttons, whether it needs the 0x91 wake-up, its native report format, motion, gate shape
and default calibration.

| Kind | Transport | Wake-up | Input report | Rumble |
|---|---|---|---|---|
| Switch 2 Pro (`2069`) | USB, BLE | 0x91 commands on USB interface 1 (`VendorUSB`) | `0x09` (or `0x05` while motion is on) | HD Rumble 2, report `0x02`, 250 Hz |
| NSO GameCube (`2073`) | USB, BLE | same | `0x0A` | on/off motor, report `0x03`, 4 ms duty cycle |
| NSO N64 (`2019`) | USB, classic Bluetooth | none (macOS does the handshake) | `0x30` (Switch 1) | Switch 1 rumble, report `0x10`, 15 ms |

`ControllerHub` owns the connected controllers:
- **Discovery:** `HIDLink` (IOHIDManager, never seized, so games still see the devices) reports devices by
  their registry object; `BLELink` connects the Switch 2 family over BLE (kind taken from the advertisement).
- **Wake-up and watchdog:** Switch 2 controllers get the start-up sequence on connect and again if reports
  stop for 2 s (sleep, host reset). The N64 over Bluetooth is asked for full reports and vibration.
- **Players:** P1–P8, player lights, swapping.
- **Identity and profiles:** each controller's `deviceKey` (N64: Bluetooth address; Switch 2 family:
  SHA-256 fingerprint of the flash serial, read at connect over USB or BLE). `ProfileStore.assigned` maps it
  to that controller's own profile (created from the kind's default on first connect).
- **Parsing** into a common `ControllerInput`: pressed button names, sticks, triggers, battery, motion.
- **Battery** polling (N64 subcommand 0x50, Switch 2 command 0x0B) and history.
- **Game rumble routing:** to the exact controller by its registry ID when the game's SDL gives it, else by its
  place among the game's controllers of that kind, else to the lowest-numbered player of that kind; from any thread.
- **The game's sound** (opt-in): `GameSound` taps the audio of the running games from the Games list and of processes
  whose helper keeps alive, only while one runs. `SoundToVibration` splits each channel at 150 Hz and keeps what stands
  out from the last seconds; `HapticsEngine` adds it to the game's own rumble, below the same cap.
- **Turn off:** N64 via Switch-1 subcommand 0x06 00; BLE controllers by dropping the link.

## Getting input into games

Games read controllers through SDL. NS2 Bridge sets things up so SDL reads each controller correctly:

- **Switch 2 Pro and GameCube** are read by SDL's generic IOKit backend (`SDL_JOYSTICK_MFI=0`) with
  NS2 Bridge's mapping strings (`SDLMapping`), including firmware-independent GUIDs.
- **N64** must be read by SDL's own HIDAPI driver (the IOKit view is garbage; see research §3), so
  `SDL_JOYSTICK_HIDAPI_NINTENDO_CLASSIC=1` is set, overriding games that switch it off at normal priority.
  Engine-specific N64 mappings (N64Recomp, libultraship) are numbered for SDL2 or SDL3 depending on what the game
  actually runs (`GameAnalysis.sdl3Backend`).
- These settings reach games two ways: `launchctl setenv` for everything launched from Finder
  (Setup switch), and per game: in the environment when launched from NS2 Bridge, and in
  `~/Library/Application Support/NS2Bridge/games/<bundle id>.env`, which the helper applies at start-up
  when it's installed in the game. Those files are rewritten whenever a setting they contain changes and
  at every NS2 Bridge start.

Native Mac games that use Apple's GameController framework are out of reach: that would need a DriverKit
virtual device, which needs a paid Apple Developer account and an Apple-granted entitlement. Switch games on
nxnative's engine are the exception (next section): the engine has a front-end interface the helper can feed.

## Switch games (nxnative's engine)

NX2Apple and nxnative pack Switch games as Mac apps: a launcher (the bundle's executable) that sets the
environment and starts nxnative's engine, `Contents/MacOS/dmhost`, as a child. The engine reads controllers through
GameController and raw HID, which see none of NS2 Bridge's. Three facts make it work without touching the app:

- `dmhost` exports its front-end interface (`dm_pad_set_player`, `dm_pad_players`, `dm_motion_set_hid`,
  `dm_input_samples`, `dm_haptics_apple_set_sink`; nxnative's `dm/host/dm_input.h` and `haptics_apple.h`);
- it is signed ad-hoc without the hardened runtime, so `DYLD_INSERT_LIBRARIES` applies to it;
- the launcher applies `~/Library/Application Support/nxnative/<title ID>/env.txt` to the engine's environment.

`SwitchGames` (NS2Kit) finds the apps (`DMTitleID` in Info.plist plus `dmhost`) and keeps a marked block in each
game's `env.txt` that loads the helper. The block names a copy kept beside `env.txt`, because macOS kills a program
whose inserted library is gone (NS2 Bridge deleted or moved). `BridgeModel.refreshSwitchGames` applies the player's
choices at start, every 20 s and on change. Inside the engine the helper finds the interface with `dlsym`, skips
everything SDL, and announces itself with the Switch-game flag in its keep-alive. NS2 Bridge then sends it every
controller (`SwitchPad`: `NpadButton` bits at each controller's own Switch positions, calibrated sticks, the Pro's
motion in the Switch frame, stamped on the Mac's uptime clock, which is also the engine's `now_ns`). The helper calls
the setters straight from its receive thread, keeps the player mask, and once the game reads input registers a
vibration sink for each player it feeds; the sink's values (two bands per motor, amplitude and Hz) come back as
`SwitchVibration` and `ControllerHub.switchVibration` plays them, as HD Rumble 2 pitch codes on the Pro. Tested end to
end against a fake engine (`Tests/HelperTests/nx_test.c`).

## The game helper (`Hooks/ns2rumble.c`)

One universal dylib for SDL2 and SDL3, with no SDL link dependency. It is loaded either at launch
(`DYLD_INSERT_LIBRARIES`, for games without the hardened runtime) or permanently, by a weak load command
that `GameInstaller` adds to the game's own SDL library (originals backed up, removable). On load it:

1. applies the per-game settings file (unless the game was launched from NS2 Bridge, `NS2_LAUNCHED=1`);
2. **rewrites the game's own symbol pointers** to SDL functions (lazy/non-lazy pointer sections of every
   image except SDL itself, including images loaded later), which works under the hardened runtime;
3. wraps:
   - rumble (`SDL_GameControllerRumble`, `SDL_JoystickRumble`, `SDL_RumbleGamepad`, `SDL_RumbleJoystick`,
     `SDL_GameControllerHasRumble`): Nintendo controllers' rumble goes to NS2 Bridge over UDP;
   - type/name queries, when Xbox mode is on;
   - `SDL_SetHint` / `SDL_SetHintWithPriority`: hints that would switch off the N64's driver are dropped;
   - `SDL_GameControllerGetAxis` / `SDL_GetGamepadAxis`, and the axis events of the calls below: stick values of
     Nintendo controllers on the IOKit path are rescaled with NS2 Bridge's calibration (`NS2_STICKCAL_<pid>`), so
     full tilt reads 100%;
   - `SDL_PollEvent` / `SDL_PeepEvents`: 2 s after start and every 5 s, reports each Nintendo controller's
     SDL driver to NS2 Bridge (on change), so a misread N64 is flagged in the Games tab;
   - `SDL_GameControllerOpen` / `SDL_OpenGamepad`: the same report when a controller is opened;
   - `SDL_PollEvent` / `SDL_PeepEvents` / `SDL_PumpEvents` also service the **virtual gamepads**: games can't
     see Switch 2 controllers over Bluetooth (NS2 Bridge holds the connection), so NS2 Bridge streams them to
     every running helper (`VirtualGamepad`, UDP back to the helper's port, which it announces every second)
     and the helper attaches an SDL virtual gamepad per controller, detaching it when updates stop. SDL3
     (found among the loaded images, also when sdl2-compat loaded it privately) adds the gyro and
     accelerometer as virtual sensors; SDL 2.24+ gets input and rumble. Rumble on a virtual pad goes to the
     Bluetooth controller. The same model as Steam Input on macOS: games launched with the helper. A game that
     waits for events instead of asking for them is served by a timer on its main run loop;
4. carries a version marker (`NS2RUMBLE_VERSION=<n>`) so NS2 Bridge can offer to update installed copies.

UDP packets to `127.0.0.1:26761` (little-endian): `NS2H` hello (pid, SDL major); `NS2R` rumble (low,
high, duration ms, product ID); `NS2B` driver report (pid, product ID, SDL GUID byte 14, SDL major); `NS2K`
keep-alive (with a Switch-game flag); `NS2Q` a Switch game's vibration. Full layouts:
[helper protocol](reference/helper-protocol.md).

## Sequences

**Connecting a Switch 2 controller over Bluetooth** (`BLELink`). Commands go one at a time, each after its reply.

```mermaid
sequenceDiagram
  participant App as NS2 Bridge (BLELink)
  participant BT as macOS Bluetooth
  participant C as Controller
  App->>BT: scan (Nintendo company ID 0x0553)
  C-->>App: advertisement (SYNC held)
  App->>BT: connect, discover characteristics
  App->>C: subscribe: own report (0x09 / 0x0A) or 0x05 for motion
  App->>BT: setDesiredConnectionLatency(level −12) → 7.5 ms
  loop one command per reply
    App->>C: 0C 02 / 0C 04 feature mask, enable
    C-->>App: reply 0C 01 …
  end
  App->>C: 0C 05 disable IMU → 0C 06 configure → 0C 04 enable IMU (Pro)
  C-->>App: feature info: IMU 07 (configured)
  C-->>App: input reports, one per connection event (133/s)
```

**A Bluetooth controller inside a game** (helper's virtual gamepad):

```mermaid
sequenceDiagram
  participant G as Game (SDL)
  participant H as Helper (in the game)
  participant A as NS2 Bridge
  H->>A: NS2K keep-alive (every second)
  A->>H: NS2V state at the report rate
  G->>H: SDL_PollEvent (wrapped)
  H->>G: SDL_AttachVirtualJoystick (SDL3: with sensors)
  G->>G: gamepad added; game opens it
  loop each frame
    G->>H: virtual gamepad Update callback
    H->>G: axes, buttons, gyro/accel
  end
  G->>H: rumble
  H->>A: NS2R, device = Bluetooth
  A->>A: rumble the Bluetooth controller
  Note over H,A: no NS2V for 1 s → the helper detaches the gamepad
```

## Rumble without touching the game (`Hooks/NS2FF`)

A CFPlugIn implementing the macOS ForceFeedback device interface. NS2 Bridge adds it to each
controller's `IOCFPlugInTypes` registry property (merged with macOS's own entries, never replacing them;
the path is given relative to `/System/Library/Extensions`, as the framework requires) and removes it on
quit. SDL's IOKit backend then reports rumble support and sends its effects, which the plug-in forwards as
`NS2R` packets. Applies to controllers SDL reads through IOKit.

## Motion and DSU

- Motion mode: Off, Always on, or **Automatic** (default): the model asks twice a second which DSU slots have
  listeners (`listeningSlots`) and whether a Switch game runs, and switches a USB Pro to 0x05 only while one does.
  Over Bluetooth, where games never read the Pro directly, it sends 0x05 unless motion is Off.
- `OrientationFilter` (Mahony-style gyro + accelerometer) drives the Motion tab's SceneKit 3D view.
- `MotionDecoder` reads report 0x05's IMU fields into SDL's sensor frame (accel in g, gyro in °/s), with
  SDL's scale selection based on the IMU clock rate, measured against the Mac's clock. `GyroCalibrator`
  averages a still period into a per-controller offset.
- `DSUServer` implements the CemuHook protocol (version, port info, pad data; CRC32; clients expire after
  5 s). Slots 0–3 are players 1–4. Every controller kind is mapped to DualShock positions; motion is
  converted from SDL's frame to the DSU frame.

## Games analysis and installation

`GameAnalyzer` inspects an app through its symbol tables (read by `MachOPatcher`, since `nm` only exists with Apple's
developer tools), `codesign` and string scans: SDL rumble imports (SDL2/SDL3), static SDL, hardened runtime and
library validation, engine (N64Recomp / libultraship), sdl2-compat, whether its SDL has the N64 driver (otherwise the
N64 is hidden from it), and whether game code names the hints that switch it off. `GameInstaller` + `MachOPatcher`
install, update and remove the helper: new files are always written beside the original and swapped in atomically (the
kernel kills processes that load a signed file changed in place), then re-signed only as far as macOS requires. A step
that fails undoes the ones before it, and the originals only go back into the build they came from (compared by the
build's UUID).

## Threading

| Work | Where |
|---|---|
| USB HID reports | main run loop, also while a menu is open (common modes); up to ≈ 250/s per controller |
| 0x91 commands | serial background queue (blocking bulk transfers) |
| Bluetooth LE | its own `.userInteractive` queue |
| Haptics | one strict `DispatchSourceTimer` per controller, stopping itself when idle |
| Game rumble | UDP listener queue → controller's haptics directly (never the main thread) |
| The game's sound | Core Audio's reader on its own queue → controller's haptics directly |
| DSU | its own queue; packets built from the main thread's reports |
| UI | SwiftUI, the selected controller published at 60 Hz |

## Files

| Path | What |
|---|---|
| `Sources/NS2Kit/` | Library: transports, protocols, controllers, haptics, motion, DSU, calibration, analyzer, installer |
| `Sources/NS2BridgeApp/` | SwiftUI app and menu bar items |
| `Sources/ns2probe/` | Command-line probe used for reverse engineering and captures |
| `Hooks/` | `ns2rumble.c` (game helper), `NS2FF/` (force-feedback plug-in) |
| `tools/`, `scripts/sdl-check.sh` | Checks a game's own SDL against Nintendo controllers |
| `scripts/` | Build, release, test and privacy-scan scripts ([command line](reference/command-line.md#scripts)) |
| `Tests/` | Unit tests, the helper's end-to-end tests and the connection tests ([testing](development/testing.md)) |
| `research/` | Raw captures, measurements and reproduction scripts |
