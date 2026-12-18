import Foundation

/// What the simulated sensor is reporting at one moment. Invented, never measured.
public struct SimulatedReading: Sendable, Equatable {
    /// Saturation in percent, or nil while the sensor is still searching.
    public var spo2: Int?
    /// Pulse in beats per minute, or nil when there is none to report.
    public var pulse: Int?
    /// Perfusion index in percent, for the profiles that carry one.
    public var perfusionIndex: Double?
    /// Whether a finger is in the clip or the band is worn.
    public var contact: Bool

    public init(spo2: Int?, pulse: Int?, perfusionIndex: Double? = nil, contact: Bool = true) {
        self.spo2 = spo2
        self.pulse = pulse
        self.perfusionIndex = perfusionIndex
        self.contact = contact
    }

    /// Beat-to-beat interval for a heart-rate band, from the pulse.
    public var rrIntervalMillis: Double? {
        guard contact, let pulse, pulse > 0 else { return nil }
        return 60_000 / Double(pulse)
    }

    static let noFinger = SimulatedReading(spo2: nil, pulse: nil, contact: false)
}

/// Builds the bytes each profile notifies, in the layout its BluetoothEngine decoder reads.
///
/// Fields a decoder ignores are zero rather than invented. A reading without contact, or without
/// SpO₂, uses the profile's own "no reading" form; where the decoder has none, the frame decodes
/// to nothing, as the real device's would.
public enum FrameEncoder {
    public static func measurement(_ profile: SimulatedProfile, _ reading: SimulatedReading) -> Data {
        let r = reading.contact ? reading : .noFinger
        switch profile {
        case .plx: return plx(r)
        case .heartRate: return heartRate(r)
        case .creativeSP20: return creative(r, contactStatus: true, batteryBand: 3)
        case .pc60FW: return creative(r.spo2 == nil || r.pulse == nil ? .noFinger : r, contactStatus: false, batteryBand: 0)
        case .berryMed: return berry(r)
        case .o2Ring: return viatom(r)
        case .mightySat: return mightySat(r)
        case .vtm20F: return vtm20F(r)
        case .jumper: return jumper(r)
        }
    }

    // MARK: Standard profiles

    /// PLX Continuous Measurement: flags, SpO₂ and PR as SFLOATs, device and sensor status, and
    /// pulse amplitude index.
    static func plx(_ r: SimulatedReading) -> Data {
        var bytes: [UInt8] = [0x18] // device and sensor status present, PAI present
        bytes += le16(r.spo2.map { SFLOAT.encode(mantissa: $0) } ?? SFLOAT.nan)
        bytes += le16(r.pulse.map { SFLOAT.encode(mantissa: $0) } ?? SFLOAT.nan)
        // Bit 11, sensor unconnected, is how a PLX oximeter says the finger is out.
        let status: UInt32 = r.contact ? 0 : 1 << 11
        bytes += [UInt8(status & 0xFF), UInt8((status >> 8) & 0xFF), UInt8((status >> 16) & 0xFF)]
        let pai = r.perfusionIndex.map { SFLOAT.encode(mantissa: Int(($0 * 100).rounded()), exponent: -2) }
        bytes += le16(pai ?? SFLOAT.nan)
        return Data(bytes)
    }

    /// Heart Rate Measurement: contact supported, contact state, 8-bit rate and one RR interval
    /// in 1/1024 s.
    static func heartRate(_ r: SimulatedReading) -> Data {
        guard r.contact, let pulse = r.pulse else { return Data([0x04, 0]) }
        var bytes: [UInt8] = [0x06, UInt8(clamping: pulse)]
        if let rr = r.rrIntervalMillis {
            bytes[0] |= 0x10
            bytes += le16(UInt16(clamping: Int((rr * 1024 / 1000).rounded())))
        }
        return Data(bytes)
    }

    // MARK: Vendor profiles

    /// The `AA 55 0F 08 01` parameter frame shared by the SP-20 and the PC-60FW. The SP-20 marks
    /// a missing finger in its status byte and carries a battery band; the PC-60FW has neither.
    static func creative(_ r: SimulatedReading, contactStatus: Bool, batteryBand: UInt8) -> Data {
        let status: UInt8 = contactStatus && !r.contact ? 2 : 0
        var bytes: [UInt8] = [0xAA, 0x55, 0x0F, 0x08, 0x01,
            UInt8(clamping: r.spo2 ?? 0), UInt8(clamping: r.pulse ?? 0), 0,
            UInt8(clamping: Int(((r.perfusionIndex ?? 0) * 10).rounded())), status, batteryBand << 6]
        bytes.append(CRC8.maxim(bytes))
        return Data(bytes)
    }

    /// BCI five-byte frame: sync bit, pleth, status with the pulse's high bit, pulse, SpO₂.
    static func berry(_ r: SimulatedReading) -> Data {
        let pulse = min(r.pulse ?? 0, 254)
        var status: UInt8 = UInt8((pulse >> 7) & 1) << 6
        if !r.contact { status |= 0x10 }
        if r.contact && (r.spo2 == nil || r.pulse == nil) { status |= 0x20 }
        let oxygen = r.spo2.map { UInt8(clamping: $0) } ?? 127
        return Data([0x80 | 0x05, r.contact ? 50 : 0, status, UInt8(pulse & 0x7F), oxygen])
    }

    /// Legacy Viatom 0x17 live-reading response: fixed header, 13-byte payload whose first two
    /// bytes are SpO₂ and pulse (255 when absent), and CRC-8/0x07.
    static func viatom(_ r: SimulatedReading) -> Data {
        var bytes: [UInt8] = [0x55, 0x00, 0xFF, 0x00, 0x00, 0x0D, 0x00]
        bytes += [UInt8(clamping: r.spo2 ?? 255), UInt8(clamping: r.pulse ?? 255)]
        bytes += [UInt8](repeating: 0, count: 11)
        bytes.append(CRC8.poly07(bytes))
        return Data(bytes)
    }

    /// MightySat 19-byte live frame with PI in hundredths. Without a valid reading the values are
    /// zero, which the decoder rejects.
    static func mightySat(_ r: SimulatedReading) -> Data {
        let valid = r.spo2 != nil && r.pulse != nil
        let pi = valid ? UInt16(clamping: Int(((r.perfusionIndex ?? 0) * 100).rounded())) : 0
        var bytes: [UInt8] = [0x77, 17, 0x05, 0, 0, 0, 0, 0,
            UInt8(clamping: valid ? r.spo2! : 0), 0, UInt8(clamping: valid ? r.pulse! : 0), 0, 0, 0]
        bytes += le16(pi)
        bytes += [0, 0]
        bytes.append(CRC8.poly07(bytes.dropFirst(2)))
        return Data(bytes)
    }

    /// MightySat status response with the `63 10` discriminator that permits activation.
    public static var mightySatStatus: Data {
        var bytes: [UInt8] = [0x77, 20, 0x01, 0x63, 0x10]
        bytes += [UInt8](repeating: 0, count: 16)
        bytes.append(CRC8.poly07(bytes.dropFirst(2)))
        return Data(bytes)
    }

    /// FS20F parameter frame: status (0 finger in, 1 out), pulse, SpO₂, PI in thousandths
    /// big-endian, and an additive checksum over the bytes after FE.
    static func vtm20F(_ r: SimulatedReading) -> Data {
        let pi = UInt16(clamping: Int(((r.perfusionIndex ?? 0) * 1000).rounded()))
        var bytes: [UInt8] = [0xFE, 10, 0x55, r.contact ? 0 : 1,
            UInt8(clamping: r.pulse ?? 0), UInt8(clamping: r.spo2 ?? 0), UInt8(pi >> 8), UInt8(pi & 0xFF), 0]
        bytes.append(bytes.dropFirst().reduce(UInt8(0), &+))
        return Data(bytes)
    }

    /// Jumper `81` notification: pulse, SpO₂, PI in tenths. Without a reading the values are the
    /// device's out-of-range markers, which the decoder drops.
    static func jumper(_ r: SimulatedReading) -> Data {
        guard let spo2 = r.spo2, let pulse = r.pulse else { return Data([0x81, 0xFF, 0x7F, 0]) }
        return Data([0x81, UInt8(clamping: pulse), UInt8(clamping: spo2),
            UInt8(clamping: Int(((r.perfusionIndex ?? 0) * 10).rounded()))])
    }

    static func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
}

/// IEEE-11073 16-bit SFLOAT: 4-bit exponent, 12-bit mantissa.
enum SFLOAT {
    static let nan: UInt16 = 0x07FF

    static func encode(mantissa: Int, exponent: Int = 0) -> UInt16 {
        let m = min(max(mantissa, -2046), 2045)
        return UInt16((exponent & 0xF) << 12) | UInt16(m & 0x0FFF)
    }
}

enum CRC8 {
    /// CRC-8/MAXIM (reflected 0x8C), used by the Creative AA 55 frames.
    static func maxim(_ bytes: some Sequence<UInt8>) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 { crc = crc & 1 == 0 ? crc >> 1 : (crc >> 1) ^ 0x8C }
        }
        return crc
    }

    /// CRC-8 with polynomial 0x07, used by the Viatom and MightySat frames.
    static func poly07(_ bytes: some Sequence<UInt8>) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 { crc = crc & 0x80 == 0 ? crc << 1 : (crc << 1) ^ 0x07 }
        }
        return crc
    }
}
