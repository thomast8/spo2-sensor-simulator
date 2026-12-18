import Foundation

/// One sensor the simulator can pretend to be: the GATT a real one exposes, the name it
/// advertises, and how it starts streaming.
///
/// Each case copies a profile `BluetoothEngine.SupportedDevices` accepts. Nadir chooses a decoder
/// from the connected GATT plus, for vendor profiles, the advertised name, so both have to match
/// what the decoder expects. `SensorSimulatorCheck` asks BluetoothEngine which decoder each case
/// gets, and the tests fail when that is not the intended one.
public enum SimulatedProfile: String, CaseIterable, Identifiable, Sendable {
    case plx
    case heartRate
    case creativeSP20
    case berryMed
    case o2Ring
    case mightySat
    case vtm20F
    case pc60FW
    case jumper

    public var id: String { rawValue }

    /// How much evidence there is that a real device of this kind works with Nadir. Mirrors
    /// Nadir's Settings › Sensor compatibility page.
    public enum Evidence: String, Sendable, CaseIterable {
        /// A real device of this profile was tested with Nadir.
        case testedOnHardware
        /// Decoded from published protocol evidence; no device of this family was tested.
        case experimental

        public var title: String {
            switch self {
            case .testedOnHardware: "Real device tested with Nadir"
            case .experimental: "Experimental: decoder built from published captures"
            }
        }
    }

    /// When the simulated device starts sending readings after a central subscribes.
    public enum Startup: Sendable, Equatable {
        /// Notifies on its own once subscribed.
        case onSubscribe
        /// Streams only after a specific enable command arrives.
        case afterEnableCommand
        /// Sends one reading per live-reading request; nothing between requests.
        case perRequest
        /// Answers a status query, then streams once a separate activation command arrives.
        case statusThenActivation
    }

    public var title: String {
        switch self {
        case .plx: "Standard pulse oximeter (PLX)"
        case .heartRate: "Standard heart-rate band"
        case .creativeSP20: "Creative SP-20"
        case .berryMed: "Berry/BCI BM1000"
        case .o2Ring: "Wellue O2Ring (legacy Viatom)"
        case .mightySat: "Masimo MightySat Rx"
        case .vtm20F: "Wellue FS20F (VTM 20F)"
        case .pc60FW: "Viatom PC-60FW"
        case .jumper: "Jumper (My Oximeter)"
        }
    }

    public var detail: String {
        switch self {
        case .plx:
            "Bluetooth PLX service 0x1822, as on the Medisana PM100: continuous measurement with "
                + "sensor status and perfusion index, PLX features and battery level."
        case .heartRate:
            "Bluetooth Heart Rate service 0x180D, as on WHOOP and Fitbit in heart-rate broadcast mode: "
                + "heart rate, beat-to-beat RR intervals and skin contact. No SpO₂."
        case .creativeSP20:
            "Vendor service FFF0. Sends readings only after Nadir writes the documented enable command."
        case .berryMed:
            "BCI five-byte stream. Nadir accepts only the exact names BerryMed and BM1000, BM1000B, "
                + "BM1000C, BM1000E, so this name cannot be marked as simulated."
        case .o2Ring:
            "Legacy Viatom service. Sends one reading for each live-reading request, which Nadir repeats "
                + "every two seconds."
        case .mightySat:
            "Answers Nadir's status query first and streams only after the activation command that "
                + "status allows. Frames without a valid reading decode to nothing, so no-finger is silence."
        case .vtm20F:
            "Vendor service FFE0. Nadir accepts only the exact name VTM 20F, so this name cannot be "
                + "marked as simulated."
        case .pc60FW:
            "Nordic UART variant with the PC-60F_SN name prefix. Without a valid reading it reports no contact."
        case .jumper:
            "Jumper GATT pair. Nadir accepts only the exact name My Oximeter, so this name cannot be "
                + "marked as simulated. Frames without a valid reading decode to nothing."
        }
    }

    public var evidence: Evidence {
        switch self {
        case .plx, .heartRate, .creativeSP20: .testedOnHardware
        case .berryMed, .o2Ring, .mightySat, .vtm20F, .pc60FW, .jumper: .experimental
        }
    }

    /// Whether this profile reports SpO₂. A heart-rate band does not.
    public var measuresSpO2: Bool { self != .heartRate }

    /// The default advertised name. Where the decoder's name rule allows it, the name says SIM, so
    /// a sensor paired from the simulator is recognisable in Nadir's sensor list and in the sensor
    /// name it saves with a session.
    public var defaultName: String {
        switch self {
        case .plx: "SIM PLX Oximeter"
        case .heartRate: "SIM HR Band"
        case .creativeSP20: "SP-20:SIM"
        case .berryMed: "BerryMed"
        // Not "O2Ring SIM": Nadir refuses names starting "O2Ring S" as the unsupported O2Ring S.
        case .o2Ring: "O2Ring-SIM"
        case .mightySat: "MightySat SIM"
        case .vtm20F: "VTM 20F"
        case .pc60FW: "PC-60F_SNSIM"
        case .jumper: "My Oximeter"
        }
    }

    /// Whether the default name can say it is simulated. False where Nadir accepts only an exact
    /// product name; rename the sensor in Nadir when you pair it instead.
    public var nameCanSaySimulated: Bool { defaultName.uppercased().contains("SIM") }

    /// The service that identifies the profile. Advertised by default; switching that off makes
    /// Nadir find it by connecting, as it must for a PM100 whose firmware omits it.
    public var primaryServiceUUID: String { services[0].uuid }

    public var startup: Startup {
        switch self {
        case .plx, .heartRate, .berryMed, .vtm20F, .pc60FW, .jumper: .onSubscribe
        case .creativeSP20: .afterEnableCommand
        case .o2Ring: .perRequest
        case .mightySat: .statusThenActivation
        }
    }

    /// The characteristic readings are notified on.
    public var measurementCharacteristicUUID: String {
        switch self {
        case .plx: UUIDs.plxContinuous
        case .heartRate: UUIDs.heartRateMeasurement
        case .creativeSP20: "FFF1"
        case .berryMed: UUIDs.berryMeasurement
        case .o2Ring: UUIDs.viatomMeasurement
        case .mightySat: UUIDs.mightySatMeasurement
        case .vtm20F: "FFE4"
        case .pc60FW: UUIDs.nordicTX
        case .jumper: UUIDs.jumperMeasurement
        }
    }

    /// The GATT the simulated device exposes, primary service first.
    public var services: [GATTService] {
        switch self {
        case .plx:
            [
                GATTService(uuid: "1822", characteristics: [
                    .init(uuid: UUIDs.plxContinuous, properties: [.notify]),
                    // Supported features: device and sensor status, pulse amplitude index; then the
                    // 24-bit status-support field, declaring "sensor unconnected" (bit 11).
                    .init(uuid: "2A60", properties: [.read], value: Data([0x42, 0x00, 0x00, 0x08, 0x00])),
                ]),
                .battery,
            ]
        case .heartRate:
            [
                GATTService(uuid: "180D", characteristics: [
                    .init(uuid: UUIDs.heartRateMeasurement, properties: [.notify]),
                    // Body sensor location: wrist.
                    .init(uuid: "2A38", properties: [.read], value: Data([0x02])),
                ]),
                .battery,
            ]
        case .creativeSP20:
            [GATTService(uuid: "FFF0", characteristics: [
                .init(uuid: "FFF1", properties: [.notify]),
                .init(uuid: "FFF2", properties: [.write, .writeWithoutResponse]),
            ])]
        case .berryMed:
            [GATTService(uuid: UUIDs.berryService, characteristics: [
                .init(uuid: UUIDs.berryMeasurement, properties: [.notify]),
            ])]
        case .o2Ring:
            [GATTService(uuid: UUIDs.viatomService, characteristics: [
                .init(uuid: UUIDs.viatomMeasurement, properties: [.notify]),
                .init(uuid: UUIDs.viatomCommand, properties: [.write]),
            ])]
        case .mightySat:
            [GATTService(uuid: UUIDs.mightySatService, characteristics: [
                .init(uuid: UUIDs.mightySatMeasurement, properties: [.notify]),
                .init(uuid: UUIDs.mightySatCommand, properties: [.writeWithoutResponse]),
            ])]
        case .vtm20F:
            [GATTService(uuid: "FFE0", characteristics: [
                .init(uuid: "FFE4", properties: [.notify]),
            ])]
        case .pc60FW:
            [GATTService(uuid: UUIDs.nordicService, characteristics: [
                .init(uuid: UUIDs.nordicTX, properties: [.notify]),
                .init(uuid: UUIDs.nordicRX, properties: [.write, .writeWithoutResponse]),
            ])]
        case .jumper:
            [GATTService(uuid: UUIDs.jumperService, characteristics: [
                .init(uuid: UUIDs.jumperMeasurement, properties: [.notify]),
            ])]
        }
    }

    public enum UUIDs {
        public static let plxContinuous = "2A5F"
        public static let heartRateMeasurement = "2A37"
        public static let batteryService = "180F"
        public static let batteryLevel = "2A19"
        public static let berryService = "49535343-FE7D-4AE5-8FA9-9FAFD205E455"
        public static let berryMeasurement = "49535343-1E4D-4BD9-BA61-23C647249616"
        public static let viatomService = "14839AC4-7D7E-415C-9A42-167340CF2339"
        public static let viatomMeasurement = "0734594A-A8E7-4B1A-A6B1-CD5243059A57"
        public static let viatomCommand = "8B00ACE7-EB0B-49B0-BBE9-9AEE0A26E1A3"
        public static let mightySatService = "54C21000-A720-4B4F-11E4-9FE20002A5D5"
        public static let mightySatMeasurement = "54C21002-A720-4B4F-11E4-9FE20002A5D5"
        public static let mightySatCommand = "54C21001-A720-4B4F-11E4-9FE20002A5D5"
        public static let nordicService = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
        public static let nordicRX = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
        public static let nordicTX = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"
        public static let jumperService = "CDEACB80-5235-4C07-8846-93A37EE6B86D"
        public static let jumperMeasurement = "CDEACB81-5235-4C07-8846-93A37EE6B86D"
    }
}

/// A GATT service as the simulator publishes it.
public struct GATTService: Sendable, Equatable {
    public let uuid: String
    public let characteristics: [GATTCharacteristic]

    public init(uuid: String, characteristics: [GATTCharacteristic]) {
        self.uuid = uuid
        self.characteristics = characteristics
    }

    /// Battery Service with a readable, notifying level. The level is answered per read rather
    /// than fixed, so it has no static value.
    public static var battery: GATTService {
        GATTService(uuid: SimulatedProfile.UUIDs.batteryService, characteristics: [
            .init(uuid: SimulatedProfile.UUIDs.batteryLevel, properties: [.read, .notify]),
        ])
    }
}

public struct GATTCharacteristic: Sendable, Equatable {
    /// The GATT property bits, with the same raw values as `CBCharacteristicProperties`.
    public struct Properties: OptionSet, Sendable, Hashable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let read = Properties(rawValue: 0x02)
        public static let writeWithoutResponse = Properties(rawValue: 0x04)
        public static let write = Properties(rawValue: 0x08)
        public static let notify = Properties(rawValue: 0x10)
    }

    public let uuid: String
    public let properties: Properties
    /// A fixed read value. Nil for characteristics whose value changes or that are not readable.
    public let value: Data?

    public init(uuid: String, properties: Properties, value: Data? = nil) {
        self.uuid = uuid
        self.properties = properties
        self.value = value
    }
}
