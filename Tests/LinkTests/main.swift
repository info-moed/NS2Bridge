import CoreBluetooth
import Foundation

var failed = false
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failed = true } }
func wait(_ s: Double) { RunLoop.main.run(until: Date() + s) }

let hub = ControllerHub(), usb = HIDLink.last!, radio = CBCentralManager.last!
func bluetooth(_ state: CBManagerState) { radio.q.sync { radio.state = state; hub.ble.centralManagerDidUpdateState(radio) } }
var shown: BLELink.State?
hub.onBLEState = { shown = $0 }
hub.bluetoothMotion = true
bluetooth(.poweredOff)
hub.start(); wait(0.1)
check(shown == .off, "Bluetooth that was off from the start is shown as off")
bluetooth(.poweredOn)

// A Pro is plugged in; an emulator asks for motion while its setup still waits.
usb.onDeviceChange?(true, HIDDeviceInfo(id: 1, productID: 0x2069, locationID: 1))
wait(0.1); hub.motionEnabled = true; wait(0.8)
check(VendorUSB.format == 0x05, "motion switched on during the USB setup")
usb.onDeviceReport?([0x05] + [UInt8](repeating: 0, count: 63), 0, 1); wait(0.05)
check(hub.controllers.first?.lastInput?.charging == true, "plugged in with motion on: charging, not full")

// A second Pro over Bluetooth is player 2; then it sleeps and a GameCube controller takes its place.
hub.ble.connect()
let pro = CBPeripheral(0x2069), gameCube = CBPeripheral(0x2073)
radio.sync(pro); wait(1)
check(pro.led == ControllerHub.ledMask(2), "player 2's light over Bluetooth")
radio.cancelPeripheralConnection(pro); wait(0.1)
radio.sync(gameCube); wait(0.4)
check(hub.controller(id: "ble")?.lastInput != nil, "a GameCube controller after a Pro gives input")

// Bluetooth off and on; macOS doesn't report the lost link by itself.
bluetooth(.poweredOff); bluetooth(.poweredOn)
let last = CBPeripheral(0x2069)
radio.sync(last); wait(0.4)
check(hub.ble.isConnected, "SYNC works after Bluetooth was off")
radio.q.sync { hub.ble.centralManager(radio, didDisconnectPeripheral: pro, error: nil) }
check(hub.ble.isConnected, "a late goodbye from an earlier controller changes nothing")

// A vibration ends for the controller too, whatever ends it.
let wireless = hub.controller(id: "ble")!, wired = hub.controllers.first { $0.transport == .usb }!
func vibrates(_ frame: [UInt8], at i: Int = 2) -> Bool { frame.count > i + 4 && HDRumble2Encoder.unpack(Array(frame[i..<i + 5])).loAmp > 0 }
func ends(_ c: ConnectedController, _ what: String, _ frame: () -> [UInt8], _ stop: () -> Void) {
    c.haptics.setContinuous(left: HapticLevel(0.5), right: HapticLevel(0.5)); wait(0.1)
    let before = vibrates(frame()); stop(); wait(0.1)
    check(before && !vibrates(frame()), "vibration ends: " + what)
}

// A game's sound is felt, by the controllers that have it on, while the game runs.
let sound = GameSound(); sound.firstPause = 0.5; sound.onLevels = { hub.soundVibration(left: $0, right: $1) }
wired.haptics.soundStrength = 1
sound.listen(to: [77]); wait(0.1)
check(Sound.made == 0 && sound.heard == nil, "a game that made no sound yet is waited for")
Sound.playing = true; Sound.refuse = true; sound.listen(to: [77]); wait(0.1)
check(Sound.made == 1 && Sound.open == [0, 0, 0] && sound.heard == nil, "macOS refuses: nothing is left behind")
Sound.refuse = false; wait(0.5); sound.listen(to: [77, 77]); wait(0.1); Sound.play(0)
check(Sound.made == 2 && sound.heard == false && !vibrates(usb.output), "it tries again; silence is not felt")
sound.listen(to: [77]); wait(0.05); let early = Sound.made; wait(1); sound.listen(to: [77]); wait(0.05)
check(early == 2 && Sound.made == 3 && Sound.open == [1, 1, 1], "only silence: it starts over after a pause (allowed meanwhile?)")
Sound.play(0.5)
check(sound.heard == true && vibrates(usb.output) && !vibrates(usb.output, at: 18), "a hit on the left is felt on the left")
check(!vibrates(last.rumble), "a controller that has it off feels nothing")
Sound.play(0.5, long: true); Sound.rate = 44_100; sound.listen(to: [77]); wait(0.2)
check(Sound.made == 4 && Sound.open == [1, 1, 1], "another output: a fresh start")
Sound.play(0.5); check(!vibrates(usb.output), "music that plays on is no new hit")
wait(0.5); sound.listen(to: [77]); wait(0.05); check(Sound.made == 4, "the same game: nothing starts over")
Sound.play(0, long: true); Sound.play(0.5); let felt = vibrates(usb.output); wait(0.4)
check(felt && !vibrates(usb.output), "no more sound arrives: the vibration ends")
Sound.playing = false; sound.listen(to: [77]); wait(0.1); check(Sound.open == [0, 0, 0] && sound.heard == nil, "the game ended: not listening")
ends(wireless, "while the link is busy", { last.rumble }) {
    radio.q.sync { last.canSendWriteWithoutResponse = false }
    wireless.haptics.stopAll(); wait(0.3)
    radio.q.sync { last.canSendWriteWithoutResponse = true }
}
ends(wireless, "another player number", { last.rumble }) { hub.assign(wireless, toPlayer: 3) }
ends(wired, "its player number goes to another controller", { usb.output }) { hub.assign(wireless, toPlayer: wired.player) }
ends(wireless, "Turn Off", { last.rumble }) { hub.disconnect(wireless) }
check(!hub.ble.isConnected && hub.controller(id: "ble") == nil, "Turn Off disconnects")
ends(wired, "the app quits", { usb.output }) {
    hub.prepareToQuit(); check(!vibrates(usb.output), "vibration ends: before the app is gone")
    hub.soundVibration(left: HapticLevel(1), right: HapticLevel(1))
}
check(VendorUSB.format == 0x09, "quitting ends motion mode over USB")
exit(failed ? 1 : 0)
