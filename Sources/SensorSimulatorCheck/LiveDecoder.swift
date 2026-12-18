import BluetoothEngine
import CoreBluetooth
import Foundation
import SensorSimulatorKit

/// What Nadir's decoder made of one frame the simulator sent.
public struct DecodedReading: Sendable, Equatable {
    public let spo2: Double?
    public let pulse: Double?
    public let perfusionIndex: Double?
    public let rrIntervalsMillis: [Double]?
    public let contact: Bool
}

/// Decodes the simulator's outgoing frames as it sends them, through the decoder Nadir would
/// choose for the same GATT and name, with the same per-stream framing state. The app shows the
/// result beside what it meant to send, so a mismatch is visible before Nadir is even involved.
public struct LiveDecoder {
    private let parser: (any MeasurementParser)?
    private var buffer = Data()

    public init(profile: SimulatedProfile, name: String) {
        parser = DecoderCheck.connectedParser(profile, name: name)
    }

    /// Readings decoded from this frame; empty when it carries none (a status reply, a split
    /// frame's first half, or a profile that sends nothing usable without a finger).
    public mutating func decode(_ frame: OutgoingFrame) -> [DecodedReading] {
        guard let parser else { return [] }
        return parser.measurements(characteristic: CBUUID(string: frame.characteristicUUID), value: frame.value, buffer: &buffer)
            .map {
                DecodedReading(spo2: $0.spo2, pulse: $0.pulseRate, perfusionIndex: $0.perfusionIndex,
                               rrIntervalsMillis: $0.rrIntervalsMillis, contact: $0.contactDetected)
            }
    }
}
