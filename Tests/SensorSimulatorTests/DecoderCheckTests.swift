import BluetoothEngine
import Foundation
import SensorSimulatorCheck
import SensorSimulatorKit
import Testing

/// Every simulated profile, judged by the BluetoothEngine revision Nadir ships.
struct DecoderCheckTests {
    /// Pulse above 127 needs the BCI high bit; PI 2.7 catches a wrong scale on any vendor's PI field.
    static let reading = SimulatedReading(spo2: 93, pulse: 147, perfusionIndex: 2.7)

    /// The profiles whose decoder reports a perfusion index.
    static let carriesPI: Set<SimulatedProfile> = [.plx, .creativeSP20, .pc60FW, .mightySat, .vtm20F, .jumper]

    @Test(arguments: SimulatedProfile.allCases)
    func nadirPicksTheIntendedDecoderOnceConnected(_ profile: SimulatedProfile) {
        let parser = DecoderCheck.connectedParser(profile, name: profile.defaultName)
        #expect(DecoderCheck.name(of: parser) == DecoderCheck.expectedParserName(profile))
    }

    @Test(arguments: SimulatedProfile.allCases)
    func theAdvertisementAloneIsEnoughForNadirsScan(_ profile: SimulatedProfile) {
        let parser = DecoderCheck.advertisedParser(profile, name: profile.defaultName, advertisesService: true)
        #expect(DecoderCheck.name(of: parser) == DecoderCheck.expectedParserName(profile))
    }

    /// Vendor decoders need the product name; a wrong one must not reach them, or the simulator's
    /// name would be lying about what Nadir accepts.
    @Test(arguments: SimulatedProfile.allCases.filter { ![.plx, .heartRate].contains($0) })
    func vendorProfilesNeedTheirProductName(_ profile: SimulatedProfile) {
        #expect(DecoderCheck.connectedParser(profile, name: "Nadir sensor simulator") == nil)
    }

    @Test(arguments: SimulatedProfile.allCases)
    func readingsDecodeToTheValuesTheSimulatorSent(_ profile: SimulatedProfile) throws {
        let (measurements, notes) = DecoderCheck.session(profile, readings: [Self.reading, Self.reading, Self.reading])
        #expect(measurements.count == 3, "notes: \(notes)")
        let decoded = try #require(measurements.last)
        #expect(decoded.contactDetected)
        #expect(decoded.pulseRate == 147)
        if profile.measuresSpO2 {
            #expect(decoded.spo2 == 93)
        } else {
            #expect(decoded.spo2 == nil)
            let rr = try #require(decoded.rrIntervalsMillis?.first)
            #expect(abs(rr - 60_000 / 147) < 1)
        }
        if Self.carriesPI.contains(profile) {
            let pi = try #require(decoded.perfusionIndex)
            #expect(abs(pi - 2.7) < 0.001)
        } else {
            #expect(decoded.perfusionIndex == nil)
        }
    }

    /// The safety-relevant direction: a finger out must never reach Nadir as a saturation.
    @Test(arguments: SimulatedProfile.allCases)
    func noFingerNeverDecodesAsASaturation(_ profile: SimulatedProfile) {
        let out = SimulatedReading(spo2: 97, pulse: 60, perfusionIndex: 3, contact: false)
        let (measurements, _) = DecoderCheck.session(profile, readings: [out, out])
        #expect(measurements.allSatisfy { $0.spo2 == nil && $0.pulseRate == nil })
        // Profiles that can say "no finger" must say it, not merely send nothing.
        if [.plx, .heartRate, .creativeSP20, .berryMed, .vtm20F].contains(profile) {
            #expect(measurements.count == 2)
            #expect(measurements.allSatisfy { !$0.contactDetected })
        }
    }

    @Test(arguments: SimulatedProfile.allCases)
    func searchingSendsNoSaturation(_ profile: SimulatedProfile) {
        let searching = SimulatedReading(spo2: nil, pulse: nil, contact: true)
        let (measurements, _) = DecoderCheck.session(profile, readings: [searching])
        #expect(measurements.allSatisfy { $0.spo2 == nil })
    }

    /// The handshakes are part of what the simulator checks: it streams only after Nadir's
    /// decoder sends exactly the documented commands, in order.
    @Test func sp20StaysSilentUntilEnabled() {
        var device = SimulatorConnection(profile: .creativeSP20)
        #expect(device.tick(Self.reading).isEmpty)
        let result = device.received(write: Data([0xAA, 0x55, 0x0F, 0x03, 0x84, 0x00, 0x00]), on: "FFF2", current: Self.reading)
        #expect(!result.recognised)
        #expect(device.tick(Self.reading).isEmpty)
        _ = device.received(write: SimulatorConnection.creativeEnable, on: "FFF2", current: Self.reading)
        #expect(device.tick(Self.reading).count == 1)
    }

    @Test func mightySatRefusesActivationBeforeItsStatusIsAsked() {
        var device = SimulatorConnection(profile: .mightySat)
        let command = SimulatedProfile.UUIDs.mightySatCommand
        #expect(!device.received(write: SimulatorConnection.mightySatActivation, on: command, current: Self.reading).recognised)
        #expect(device.tick(Self.reading).isEmpty)
        let status = device.received(write: SimulatorConnection.mightySatQuery, on: command, current: Self.reading)
        #expect(status.frames.count == 1)
        #expect(device.tick(Self.reading).isEmpty)
        #expect(device.received(write: SimulatorConnection.mightySatActivation, on: command, current: Self.reading).recognised)
        #expect(device.tick(Self.reading).count == 1)
    }

    /// The decoder's own commands must be the ones the simulator recognises, or a real Nadir
    /// connection would stall at startup.
    @Test(arguments: SimulatedProfile.allCases)
    func everyCommandNadirSendsIsRecognised(_ profile: SimulatedProfile) {
        let (_, notes) = DecoderCheck.session(profile, readings: [Self.reading, Self.reading])
        #expect(notes.allSatisfy { !$0.hasPrefix("Unrecognised") && !$0.hasPrefix("Activation before") }, "\(notes)")
    }

    @Test func profileNamesSaySimulatedWhereTheDecoderAllowsIt() {
        let fixed: Set<SimulatedProfile> = [.berryMed, .vtm20F, .jumper]
        for profile in SimulatedProfile.allCases {
            #expect(profile.nameCanSaySimulated == !fixed.contains(profile), "\(profile)")
        }
    }
}

struct SyntheticScenarioTests {
    @Test func holdLoopBottomsOutInTheRecoveryInTheLowEighties() throws {
        let samples = stride(from: 0.0, to: SyntheticScenario.cycleLength, by: 1).map {
            ($0, SyntheticScenario.apneaCycle.reading(at: $0, manual: .init(spo2: nil, pulse: nil)).spo2 ?? 0)
        }
        let lowest = try #require(samples.min { $0.1 < $1.1 })
        #expect((80...85).contains(lowest.1))
        #expect(lowest.0 > 150, "the nadir lands after the hold ends, at \(lowest.0) s")
        #expect(samples.filter { $0.0 < 60 }.allSatisfy { $0.1 >= 98 })
    }

    @Test func belowFloorIsUnderEightyWithinTwentySecondsAndStays() {
        let readings = stride(from: 20.0, to: 600, by: 5).map {
            SyntheticScenario.belowFloor.reading(at: $0, manual: .init(spo2: nil, pulse: nil)).spo2 ?? 100
        }
        #expect(readings.allSatisfy { $0 < 80 })
    }
}

/// The simulator must check against the decoders Nadir ships, not a newer or older copy.
///
/// Reads Nadir's `App/project.yml` from a checkout at `$NADIR_REPO`, or `../nadir` beside this
/// repository. Skipped when neither exists, so check the pin by hand then.
struct PinTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let nadirProject = (ProcessInfo.processInfo.environment["NADIR_REPO"].map { URL(filePath: $0) }
        ?? root.appending(path: "../nadir")).appending(path: "App/project.yml")

    @Test(.enabled(if: FileManager.default.fileExists(atPath: nadirProject.path), "needs a Nadir checkout: set NADIR_REPO"))
    func bluetoothEngineRevisionMatchesTheApp() throws {
        let package = try String(contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        let app = try String(contentsOf: Self.nadirProject, encoding: .utf8)
        let pattern = /BluetoothEngine[^\n]*\n?[^\n]*revision:? *"?([0-9a-f]{40})/
        let simulatorPin = try #require(package.firstMatch(of: pattern)?.1)
        let appPin = try #require(app.firstMatch(of: pattern)?.1)
        #expect(simulatorPin == appPin)
    }
}
