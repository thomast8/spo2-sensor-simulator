import BluetoothEngine
import CoreBluetooth
import Foundation
import SensorSimulatorKit

/// Runs a simulated profile through BluetoothEngine the way Nadir does, so the simulator is judged
/// by the decoders the app ships rather than by its own idea of the format.
public enum DecoderCheck {
    /// The GATT inventory Nadir would read after connecting.
    public static func inventory(_ profile: SimulatedProfile) -> [ServiceInfo] {
        profile.services.map { service in
            ServiceInfo(uuid: service.uuid, knownName: nil, characteristics: service.characteristics.map {
                CharacteristicInfo(uuid: $0.uuid, knownName: nil, propertiesRaw: $0.properties.rawValue,
                                   value: $0.value, descriptors: [])
            })
        }
    }

    /// The decoder Nadir picks once connected (`SupportedDevices.parser(for:peripheralName:)`).
    public static func connectedParser(_ profile: SimulatedProfile, name: String?) -> (any MeasurementParser)? {
        SupportedDevices.parser(for: inventory(profile), peripheralName: name)
    }

    /// The decoder Nadir's scan suggests from the advertisement alone, before connecting.
    public static func advertisedParser(_ profile: SimulatedProfile, name: String?, advertisesService: Bool) -> (any MeasurementParser)? {
        let peripheral = DiscoveredPeripheral(
            id: UUID(), name: nil, rssi: -50,
            advertisedServices: advertisesService ? [profile.primaryServiceUUID] : [],
            isConnectable: true, advertisement: PeripheralAdvertisement(localName: name)
        )
        return SupportedDevices.parser(for: peripheral)
    }

    /// The decoder each profile is meant to reach.
    public static func expectedParserName(_ profile: SimulatedProfile) -> String {
        switch profile {
        case .plx: "PLXSParser"
        case .heartRate: "HeartRateParser"
        case .creativeSP20: "CreativeSP20Parser"
        case .berryMed: "BerryBCIParser"
        case .o2Ring: "LegacyViatomParser"
        case .mightySat: "MightySatParser"
        case .vtm20F: "VTM20FParser"
        case .pc60FW: "PC60FWParser"
        case .jumper: "JumperOximeterParser"
        }
    }

    public static func name(of parser: (any MeasurementParser)?) -> String? {
        parser.map { String(describing: type(of: $0)) }
    }

    /// The decoder Nadir would choose for this profile under this name, by type name; nil when
    /// Nadir would refuse it.
    public static func connectedParserName(_ profile: SimulatedProfile, name: String) -> String? {
        self.name(of: connectedParser(profile, name: name))
    }

    /// Plays one connection the way `BLECentral.startMeasurements` drives it: the parser's setup
    /// writes, then its activation writes once a frame allows them, then its polling writes. Every
    /// frame the simulator sends goes through `vitalsMeasurements`' per-stream framing. Returns the
    /// decoded readings and the simulator's notes on each write.
    public static func session(
        _ profile: SimulatedProfile, name: String? = nil, readings: [SimulatedReading]
    ) -> (measurements: [VitalsMeasurement], notes: [String]) {
        guard let parser = connectedParser(profile, name: name ?? profile.defaultName) else { return ([], ["no decoder"]) }
        var device = SimulatorConnection(profile: profile)
        var frames: [OutgoingFrame] = []
        var notes: [String] = []
        let first = readings.first ?? SimulatedReading(spo2: nil, pulse: nil)

        func write(_ command: MeasurementCommand, reading: SimulatedReading) {
            let result = device.received(write: command.value, on: command.characteristicUUID, current: reading)
            notes.append(result.note)
            frames += result.frames
        }

        for command in parser.setupCommands { write(command, reading: first) }
        if parser.requiresActivation {
            var buffer = Data()
            for frame in frames {
                let commands = parser.activationCommands(characteristic: CBUUID(string: frame.characteristicUUID),
                                                         value: frame.value, buffer: &buffer)
                guard !commands.isEmpty else { continue }
                for command in commands { write(command, reading: first) }
                break
            }
        }
        if parser.pollingInterval != nil {
            // The setup write above already asked for the first reading; each poll asks for the next.
            for reading in readings.dropFirst() {
                for command in parser.setupCommands { write(command, reading: reading) }
            }
        } else {
            for reading in readings { frames += device.tick(reading) }
        }

        var buffer = Data()
        let measurements = frames.flatMap {
            parser.measurements(characteristic: CBUUID(string: $0.characteristicUUID), value: $0.value, buffer: &buffer)
        }
        return (measurements, notes)
    }
}
