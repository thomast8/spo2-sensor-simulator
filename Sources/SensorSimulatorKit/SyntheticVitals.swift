import Foundation

/// The invented vitals the simulator reports. Nothing here is measured: every value is a function
/// of the time since the simulator started and the scenario chosen, so the same run gives the
/// same numbers and a test can predict them.
public enum SyntheticScenario: String, CaseIterable, Identifiable, Sendable {
    /// A resting diver: 98 % and 62 bpm with a little wander.
    case steady
    /// A three-minute loop: a minute breathing, a hold whose saturation stays flat then falls into
    /// the low 80s, and a recovery whose lowest reading arrives after the hold ends.
    case apneaCycle
    /// Falls under Nadir's default 80 % floor within twenty seconds and stays there.
    case belowFloor
    /// Finger in, but no saturation or pulse yet, as an oximeter shows while it is searching.
    case searching
    /// Finger out or band off.
    case noContact
    /// The values set by hand in the simulator.
    case manual

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .steady: "Steady at rest"
        case .apneaCycle: "Hold and recovery loop (3 min)"
        case .belowFloor: "Falls below 80 % and stays"
        case .searching: "Finger in, still searching"
        case .noContact: "No finger or band off"
        case .manual: "Manual values"
        }
    }

    /// The reading at `seconds` since the simulator started. `manual` supplies the hand-set values.
    public func reading(at seconds: Double, manual: SimulatedReading) -> SimulatedReading {
        let wander = sin(seconds / 7) // slow, bounded, deterministic
        switch self {
        case .steady:
            return SimulatedReading(spo2: 98, pulse: 62 + Int((wander * 2).rounded()), perfusionIndex: 4.5)
        case .apneaCycle:
            let (spo2, pulse) = Self.cycle(at: seconds.truncatingRemainder(dividingBy: Self.cycleLength))
            return SimulatedReading(spo2: Int(spo2.rounded()), pulse: Int(pulse.rounded()), perfusionIndex: 3.2)
        case .belowFloor:
            let spo2 = 76 + 22 * exp(-seconds / 6)
            return SimulatedReading(spo2: Int(spo2.rounded()), pulse: 54, perfusionIndex: 1.1)
        case .searching:
            return SimulatedReading(spo2: nil, pulse: nil, contact: true)
        case .noContact:
            return SimulatedReading(spo2: nil, pulse: nil, contact: false)
        case .manual:
            return manual
        }
    }

    public static let cycleLength = 180.0
    static let holdStart = 60.0
    static let holdEnd = 150.0
    /// Finger lag behind the lungs, which puts the nadir in the recovery.
    static let lag = 12.0

    /// Saturation and pulse at `t` seconds into the loop.
    static func cycle(at t: Double) -> (spo2: Double, pulse: Double) {
        // The finger reads arterial saturation `lag` seconds late.
        let seen = t - lag < 0 ? t - lag + cycleLength : t - lag
        let pulse: Double = switch t {
        case ..<holdStart: 66
        case ..<holdEnd: 66 - 20 * min(1, (t - holdStart) / 45) // dive reflex
        default: 70
        }
        return (arterial(at: seen), pulse)
    }

    /// Flat for the first 40 s of the hold, then falling to 82 % at the end of it, then back to 99 %.
    static func arterial(at t: Double) -> Double {
        switch t {
        case ..<(holdStart + 40): return 99
        case ..<holdEnd:
            let progress = (t - holdStart - 40) / (holdEnd - holdStart - 40)
            return 99 - 17 * progress * progress
        default:
            return 99 - 17 * exp(-(t - holdEnd) / 5)
        }
    }
}
