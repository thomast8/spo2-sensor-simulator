import Foundation

/// A notification the simulated sensor sends.
public struct OutgoingFrame: Sendable, Equatable {
    public let characteristicUUID: String
    public let value: Data

    public init(characteristicUUID: String, value: Data) {
        self.characteristicUUID = characteristicUUID
        self.value = value
    }
}

/// The device side of one connection: which commands it has received, whether it streams yet,
/// and what it answers.
///
/// A real SP-20 stays silent until it is told to send, and a MightySat must be asked for its
/// status before it accepts activation. The simulator keeps the same rules, so a reading reaching
/// Nadir also proves Nadir sent the right commands in the right order. Commands are matched on
/// exact bytes copied from each device's documentation; anything else is ignored and reported.
public struct SimulatorConnection: Sendable {
    public let profile: SimulatedProfile
    public private(set) var isStreaming: Bool
    private var statusAnswered = false

    public init(profile: SimulatedProfile) {
        self.profile = profile
        isStreaming = profile.startup == .onSubscribe
    }

    /// What a write did: frames to send now, and a line for the simulator's log.
    public struct WriteResult: Sendable, Equatable {
        public let frames: [OutgoingFrame]
        public let note: String
        /// False when the bytes were not a command this profile understands.
        public let recognised: Bool
    }

    /// The SP-20 parameter-enable command (Lepu SDK `OXY_PARAM`).
    public static let creativeEnable = Data([0xAA, 0x55, 0x0F, 0x03, 0x84, 0x01, 0xE0])
    /// The legacy Viatom 0x17 live-reading request.
    public static let viatomLiveRequest = Data([0xAA, 0x17, 0xE8, 0, 0, 0, 0, 0x1B])
    /// The MightySat startup status query.
    public static let mightySatQuery = Data([0x77, 0x02, 0x01, 0x07])
    /// The MightySat activation, valid only after a status response.
    public static let mightySatActivation = Data([0x77, 0x05, 0x03, 0x1F, 0x00, 0x03, 0xD6])

    public mutating func received(write value: Data, on characteristicUUID: String, current reading: SimulatedReading) -> WriteResult {
        let char = characteristicUUID.uppercased()
        let hex = value.map { String(format: "%02X", $0) }.joined(separator: " ")
        switch profile {
        case .creativeSP20 where char == "FFF2" && value == Self.creativeEnable:
            isStreaming = true
            return .init(frames: [], note: "Enable command received; streaming", recognised: true)
        case .o2Ring where char == SimulatedProfile.UUIDs.viatomCommand && value == Self.viatomLiveRequest:
            return .init(frames: [measurement(reading)], note: "Live-reading request answered", recognised: true)
        case .mightySat where char == SimulatedProfile.UUIDs.mightySatCommand && value == Self.mightySatQuery:
            statusAnswered = true
            return .init(frames: [.init(characteristicUUID: profile.measurementCharacteristicUUID, value: FrameEncoder.mightySatStatus)],
                         note: "Status query answered", recognised: true)
        case .mightySat where char == SimulatedProfile.UUIDs.mightySatCommand && value == Self.mightySatActivation:
            guard statusAnswered else {
                return .init(frames: [], note: "Activation before status query ignored: \(hex)", recognised: false)
            }
            isStreaming = true
            return .init(frames: [], note: "Activation received; streaming", recognised: true)
        default:
            return .init(frames: [], note: "Unrecognised write on \(characteristicUUID) ignored: \(hex)", recognised: false)
        }
    }

    /// The periodic frames for one tick, or none while the profile is not streaming.
    public func tick(_ reading: SimulatedReading) -> [OutgoingFrame] {
        isStreaming ? [measurement(reading)] : []
    }

    private func measurement(_ reading: SimulatedReading) -> OutgoingFrame {
        .init(characteristicUUID: profile.measurementCharacteristicUUID, value: FrameEncoder.measurement(profile, reading))
    }
}
