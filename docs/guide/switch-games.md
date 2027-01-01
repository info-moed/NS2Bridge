---
title: Switch games
parent: User guide
nav_order: 6
---

# Switch games (NX2Apple, nxnative)

[NX2Apple](https://github.com/LNPANDY/NX2Apple) and [nxnative](https://github.com/seedds/nxnative) turn Switch games
you own into Mac apps that run natively on Apple Silicon. On their own, those games can't see NS2 Bridge's
controllers: they read controllers through Apple's GameController framework, which doesn't list the Switch 2 Pro
on USB, the NSO GameCube or the NSO N64 controller.

NS2 Bridge plugs its controllers straight into the game's engine. The game sees them as a Switch does:

| What | How it works in the game |
|---|---|
| **Players** | Every connected controller is a player, numbered as in NS2 Bridge (P1, P2, …), over USB or Bluetooth. |
| **Buttons** | Where a Switch has them. The Switch 2 Pro is a Pro Controller, one to one. The NSO N64 uses the positions it reports to a Switch (C buttons on Y, X, ZR and −, Z on ZL). The NSO GameCube uses its own (Z on ZR, the trigger clicks on L and R). |
| **Sticks** | Your calibration from **Calibrate Sticks**, full range. |
| **Gyro** | The Switch 2 Pro's motion, in the Switch's own frame, for aiming and motion controls. |
| **Rumble** | The game's own vibration. On the Switch 2 Pro it plays as HD rumble, at the frequencies the game asks for, with NS2 Bridge's safety cap. The GameCube and N64 controllers play its strength. |

## Setting it up

Nothing to do. NS2 Bridge finds Switch game apps in **/Applications** and **~/Applications**, including ones you
pack while it runs, and lists them in the **Games** tab marked **SWITCH**. They're on from the start.

- **Turn one game off or on:** its switch in the Games tab. Reopen the game for the change to take effect.
- **Turn all of them off:** **Games → Use NS2 Bridge's controllers in every Switch game found**. A game you
  switched yourself keeps your choice.
- **A game somewhere else?** **Games → Add game…** and pick it.
- **Play** opens the game the normal way. It works just as well from Finder, the Dock or NX2Apple.

## How it works

Nothing inside the game's app changes. Each Switch game app reads a settings file of its own,
`~/Library/Application Support/nxnative/<title ID>/env.txt`, before it starts the engine. NS2 Bridge puts a copy of
its helper next to that file and adds a marked block that loads it into the engine. Your own lines stay as they are:

```
# >>> NS2 Bridge: its controllers in this game (switch it off in the Games tab)
DYLD_INSERT_LIBRARIES=/Users/<you>/Library/Application Support/nxnative/<title ID>/ns2rumble.dylib
# <<< NS2 Bridge
```

Inside the game, the helper takes each controller's state from NS2 Bridge over the loopback interface and hands it
to the engine as that player, and sends the player's vibration back. Turning the game off, removing it from the
list, or **Setup → Reset NS2 Bridge…** takes the block and the copy out again. (Deleting the block by hand doesn't
last: NS2 Bridge adds it again while the game is switched on.) A game still starts if NS2 Bridge is deleted or moved.
Details: [Architecture](../ARCHITECTURE.md#switch-games-nxnatives-engine) and the
[helper protocol](../reference/helper-protocol.md).

## Good to know

- **NS2 Bridge must be running.** Without it, the game simply sees no controllers from it.
- **Joy-Con 2s** aren't handled by NS2 Bridge. nxnative's own Bluetooth driver (its "Switch 2 controllers" setting)
  still reads them, next to NS2 Bridge's controllers.
- **Other controllers at the same time** (a DualSense, an Xbox pad): one is fine. The engine makes it player 1, so
  give NS2 Bridge's controllers the numbers from 2 up. With two or more others, their player 2 and up drop out as
  soon as one of NS2 Bridge's controllers is on: use one kind at a time then.
- **Quitting:** use ⌘Q. The engine's "hold Home to quit" only works with controllers it reads itself.
- **NX2Apple's console mode menu** is a separate app. It doesn't see NS2 Bridge's controllers. The games do.
- **Motion** follows the **Motion** tab (visible with **Setup → Advanced tools** on): *Automatic*, the default, turns
  the Switch 2 Pro's motion on while a Switch game runs.

See also: [Compatibility](../reference/compatibility.md), [Troubleshooting](../reference/troubleshooting.md#switch-games).
