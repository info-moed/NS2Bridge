---
title: Haptics
parent: User guide
nav_order: 4
---

# Haptics

The Switch 2 Pro Controller has **HD Rumble 2**: two linear motors (left and right grips), each playing two bands at
once, a deep low band and a sharper high band. Settings are saved to the controller's profile.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/tab-haptics-dark.png">
  <img src="../images/tab-haptics-light.png" alt="The Haptics tab">
</picture>

- **Vibration on / Strength** scale every vibration sent to this controller, including rumble from games.
- **Test effects:** Tap, Buzz, Heartbeat, Ramp up, each motor alone, each band alone.
- **Manual control:** drag the Low band and High band sliders to feel each band continuously; **Stop** ends it.
- **Pitch (experimental):** the raw 10-bit pitch codes: 96 steps per octave, and `0x14D` is 110 Hz. The defaults are
  the values SDL and Linux use, about 72 Hz (low band) and 167 Hz (high band).

## Feel the game's sound

Many games use little vibration or none. **Feel the game's sound** adds vibration made from the running game's sound, on
top of the game's own:

- The bass plays the low band, everything above it the high band. On the Pro, left and right sound go to the left and
  right motor.
- Only what stands out is felt, such as hits, explosions and drums. Steady sound fades within a few seconds.
- It has its own **Strength**, saved to the controller's profile; the strength at the top scales it too.

It works in every game in the [Games](games.md) tab, however you open it: also in games without rumble, in emulators, and
in [Switch games](switch-games.md) that are on. Games that play their sound from a second program (Wine, games in a web
browser) aren't heard.

macOS asks for permission when you turn it on (System Settings → Privacy & Security → Screen & System Audio Recording)
and may show its recording sign while a game runs. NS2 Bridge listens to that game only, not to the microphone, and
keeps nothing ([Privacy](../reference/privacy.md#the-games-sound)). It uses more of the controller's battery, and with
Bluetooth headphones you feel a hit a little before you hear it.

## Safe strength

Strength is capped at a safe level no matter what: open-source drivers note that the top of the range can damage
the motors.

**NSO GameCube controller:** its single motor is only on or off, as on the console. NS2 Bridge drives it fast enough
to produce three distinct strengths. **NSO N64 controller:** original-Switch rumble.
