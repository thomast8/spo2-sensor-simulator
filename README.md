# Nadir sensor simulator

A debug app for iPhone and Mac. It pretends to be one of the pulse
oximeters or heart-rate bands Nadir supports and advertises over Bluetooth. Nadir on another
device then finds it, connects and subscribes exactly as it would to the real sensor. You can
test pairing, the session gate, the SpO₂ readout, the floor alarm and the trace without a meter.

**Every reading it sends is invented.** The app keeps a "Synthetic readings" banner on screen.
Profiles whose decoder allows it advertise a name containing SIM (`SIM PLX Oximeter`,
`SP-20:SIM`), and Nadir stores that name with each session. Nadir accepts only exact product
names for BerryMed, VTM 20F and My Oximeter. For those three, rename the sensor in Nadir to
include SIM when you pair it. Delete sessions recorded against the simulator afterwards.

The app is never shipped. It has its own bundle identifiers and shares no code or store with
[Nadir](https://github.com/thomast8/nadir). It depends only on
[BluetoothEngine](https://github.com/thomast8/BluetoothEngine), at the revision Nadir pins.

## Running it

You need two devices: the simulator runs on a Mac or a second iPhone, and Nadir runs on your
phone. See "Same phone" below for why one phone is not enough.

**Mac, ready-built:** download `SensorSimulator-macOS.zip` from the latest
[release](https://github.com/thomast8/spo2-sensor-simulator/releases) and unzip it. It is ad-hoc
signed, not notarized, so clear the download flag once before opening it, then allow Bluetooth:

```sh
xattr -dr com.apple.quarantine "Sensor Simulator.app" && open "Sensor Simulator.app"
```

Every push is tested and built by GitHub Actions; a `v*` tag publishes the release. The build
needs a `BLUETOOTHENGINE_TOKEN` repository secret with read access to BluetoothEngine.

**From source**, on a Mac with Xcode and XcodeGen (`brew install xcodegen`):

```sh
cd App && xcodegen generate && open SensorSimulator.xcodeproj
```

- **Mac:** run the `SensorSimulatorMac` scheme. The app is ad-hoc signed and asks for
  Bluetooth on first launch. Allow it.
- **Second iPhone:** run the `SensorSimulator` scheme on the phone. It signs with Thomas's team.
  A free Personal Team also works if you change the team in Xcode. Allow Bluetooth when asked.
  **Keep the app on screen:** a backgrounded iPhone app stops advertising its name, and Nadir
  needs the name for every vendor profile.

Then:

1. Choose a profile and press **Start**. The Bluetooth section should show "Advertising: Yes".
2. On your phone, open Nadir › Settings › Sensors and add a sensor. The simulator appears under
   its advertised name with the decoder Nadir chose. Pair it.
3. Start a session. The simulator shows "Subscribed centrals: 1" and, beside what it is sending,
   what Nadir's own decoder reads from each frame.
4. Change the scenario at any time. Stop the simulator to change the profile or name.

| Scenario | What Nadir should show |
| --- | --- |
| Steady at rest | 98 % and about 62 bpm |
| Hold and recovery loop (3 min) | Flat at 99 % for the first 40 s of the hold, falling to about 82 %, with the lowest reading 10 to 15 s after the hold ends (hold runs 1:00 to 2:30 of each loop) |
| Falls below 80 % and stays | Under the default floor within 20 s; the floor warning or alarm |
| Finger in, still searching | Connected, contact, no SpO₂ |
| No finger or band off | Lost contact, no numbers |
| Manual values | Whatever you set, including no SpO₂ or no pulse |

"Advertise the service" off makes Nadir find the sensor only by connecting to it, as it must
for PM100 firmware that omits its service from the advertisement.

## Profiles

All nine profiles pass the decoder checks below against the BluetoothEngine revision Nadir
pins. Only the first three copy a device family that has been tested with Nadir on real hardware.

| Profile | Default name | Nadir decoder | How it starts | Real hardware tested with Nadir |
| --- | --- | --- | --- | --- |
| Standard pulse oximeter (PLX 0x1822) | SIM PLX Oximeter | PLXSParser | Streams on subscribe; PLX features and battery readable | Yes (Medisana PM100) |
| Standard heart-rate band (0x180D) | SIM HR Band | HeartRateParser | Streams on subscribe; RR interval and contact | Yes (WHOOP 5.0, Fitbit Air) |
| Creative SP-20 | SP-20:SIM | CreativeSP20Parser | Silent until Nadir writes the enable command | Yes |
| Berry/BCI BM1000 | BerryMed | BerryBCIParser | Streams on subscribe | No, experimental |
| Wellue O2Ring (legacy Viatom) | O2Ring-SIM | LegacyViatomParser | One reading per live-reading request, every 2 s | No, experimental |
| Masimo MightySat Rx | MightySat SIM | MightySatParser | Answers the status query, streams after activation | No, experimental |
| Wellue FS20F | VTM 20F | VTM20FParser | Streams on subscribe | No, experimental |
| Viatom PC-60FW (Nordic UART) | PC-60F_SNSIM | PC60FWParser | Streams on subscribe | No, experimental |
| Jumper | My Oximeter | JumperOximeterParser | Streams on subscribe | No, experimental |

`O2Ring SIM` would not work: Nadir refuses names starting `O2Ring S` as the unsupported O2Ring S.

The simulator only streams after Nadir sends each device's documented command, byte for byte,
in the documented order. A reading that reaches Nadir therefore also shows that Nadir sent the
right start-up commands. Unrecognised writes appear in the simulator's log and are ignored.

MightySat and Jumper frames without a valid reading decode to nothing, and PC-60FW has no
separate contact flag. For those three profiles, "No finger" and "Searching" look like silence
or lost contact in Nadir, as they would with the real device.

## Decoder checks

```sh
swift test                       # macOS only: BluetoothEngine needs CoreBluetooth
```

The tests run the simulator's GATT, advertisement and frames through the same BluetoothEngine
calls Nadir uses: `SupportedDevices.parser(for:peripheralName:)` once connected, the advertised
hint before connecting, and each parser's setup, activation, polling and stream framing. For
every profile they check:

- Nadir chooses the intended decoder, and a non-product name is refused.
- SpO₂, pulse, PI and RR decode to the values the simulator meant to send.
- A missing finger never decodes as a saturation.
- Every command Nadir's decoder sends is one the simulator recognises.

`PinTests` fails when this repository's `Package.swift` and Nadir's `App/project.yml` pin
different BluetoothEngine revisions. It reads Nadir from `$NADIR_REPO`, or `../nadir` beside this
checkout, and is skipped when neither exists. When Nadir bumps BluetoothEngine, bump the
revision in `Package.swift` and run `swift test` again: a decoder change can break a profile.

## Same phone

Over Bluetooth, the simulator and Nadir cannot share one iPhone. An iPhone does not receive its
own advertisements, so Nadir never discovers a peripheral that another app on the same phone
publishes. The iOS Simulator has no Bluetooth radio at all.

For testing on one phone, use Nadir's existing debug-only simulated sensor (`SimulatedVitals`).
Launch a Debug build with `-simulated-sensor`, optionally followed by `-sensor-scenario
<healthy|goesSilent|desaturates|dipsAndRecovers|losesContact|heartRateOnly|neverConnects>`. In
Xcode, add these under Scheme › Run › Arguments. It feeds invented readings straight into the
session and skips Bluetooth, pairing and decoders entirely, so it cannot test those. Release
builds cannot enable it.

## Still needs a physical device

Nothing has gone over the air yet. The Mac used to build this has a virtual Bluetooth controller
that cannot act as a peripheral. These need a Mac or iPhone with a real radio and Nadir on a
phone:

- Nadir discovers each profile by name and by service, connects and confirms a reading in
  Settings, for both the Mac and the iPhone simulator.
- iOS and macOS let the app publish the Battery and Heart Rate services. If one is refused, the
  simulator logs "Could not publish service" and continues without it.
- Long 128-bit service UUIDs and names fit the advertisement (iOS moves the name to the scan
  response).
- The SP-20 enable write, the O2Ring polling writes and the MightySat write-without-response
  handshake reach the simulator over a real link.
- Reconnection after stopping and starting the simulator mid-session, and Watch use.
- Android Nadir against the simulator. It uses the same Bluetooth protocols and should work, but
  it has not been tried.

The simulator shows that Nadir handles these protocols as BluetoothEngine implements them. It
does not show that a real device of an experimental family behaves the same way.
