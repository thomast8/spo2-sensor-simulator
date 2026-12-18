import CoreBluetooth
import Foundation
import Observation
import SensorSimulatorCheck
import SensorSimulatorKit

/// Publishes one simulated sensor over Bluetooth, so Nadir on another device discovers, connects
/// and subscribes to it exactly as it would to the real one.
///
/// Everything it sends is invented by `SyntheticScenario`. Each frame is also run through the
/// decoder Nadir would choose (`LiveDecoder`), and the screen shows both.
@MainActor
@Observable
final class PeripheralSimulator: NSObject {
    struct LogLine: Identifiable {
        let id = UUID()
        let time = Date()
        let text: String
    }

    // Settings, editable while stopped.
    var profile: SimulatedProfile = .plx
    var name = SimulatedProfile.plx.defaultName
    var advertisesService = true
    // Live controls.
    var scenario: SyntheticScenario = .steady
    var manual = SimulatedReading(spo2: 97, pulse: 60, perfusionIndex: 3.0)
    var battery = 87

    private(set) var bluetooth = "Waiting for Bluetooth"
    private(set) var isPoweredOn = false
    private(set) var isRunning = false
    private(set) var isAdvertising = false
    private(set) var subscriberCount = 0
    private(set) var isStreaming = false
    private(set) var sent: SimulatedReading?
    private(set) var sentHex = ""
    /// What Nadir's decoder read from the last measurement frame; nil when it read nothing.
    private(set) var decoded: DecodedReading?
    private(set) var framesSent = 0
    private(set) var log: [LogLine] = []
    private(set) var scenarioStart = Date()

    /// The decoder Nadir would pick for the current profile and name.
    var nadirDecoder: String? { DecoderCheck.connectedParserName(profile, name: name) }

    @ObservationIgnored private var manager: CBPeripheralManager!
    @ObservationIgnored private var characteristics: [String: CBMutableCharacteristic] = [:]
    @ObservationIgnored private var connection = SimulatorConnection(profile: .plx)
    @ObservationIgnored private var liveDecoder = LiveDecoder(profile: .plx, name: "")
    @ObservationIgnored private var subscribers: [UUID: CBCentral] = [:]
    @ObservationIgnored private var pending: [OutgoingFrame] = []
    @ObservationIgnored private var servicesToAdd = 0
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var wantsToRun = false

    override init() {
        super.init()
        manager = CBPeripheralManager(delegate: self, queue: nil)
    }

    func start() {
        wantsToRun = true
        guard isPoweredOn else { note("Will start once Bluetooth is on"); return }
        tearDown()
        isRunning = true
        connection = SimulatorConnection(profile: profile)
        liveDecoder = LiveDecoder(profile: profile, name: name)
        servicesToAdd = profile.services.count
        for service in profile.services {
            let published = CBMutableService(type: CBUUID(string: service.uuid), primary: true)
            published.characteristics = service.characteristics.map { spec in
                var permissions: CBAttributePermissions = []
                if spec.properties.contains(.read) { permissions.insert(.readable) }
                if !spec.properties.isDisjoint(with: [.write, .writeWithoutResponse]) { permissions.insert(.writeable) }
                let characteristic = CBMutableCharacteristic(
                    type: CBUUID(string: spec.uuid),
                    properties: CBCharacteristicProperties(rawValue: spec.properties.rawValue),
                    value: spec.value, permissions: permissions
                )
                characteristics[Self.key(spec.uuid)] = characteristic
                return characteristic
            }
            manager.add(published)
        }
        restartScenario()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        note("Publishing \(profile.title) as “\(name)”")
    }

    func stop() {
        wantsToRun = false
        tearDown()
        note("Stopped")
    }

    func restartScenario() { scenarioStart = Date() }

    private func tearDown() {
        ticker?.cancel()
        ticker = nil
        if manager.isAdvertising { manager.stopAdvertising() }
        manager.removeAllServices()
        characteristics = [:]
        subscribers = [:]
        pending = []
        subscriberCount = 0
        isAdvertising = false
        isRunning = false
        isStreaming = false
        sent = nil
        sentHex = ""
        decoded = nil
        framesSent = 0
    }

    private func advertise() {
        var advertisement: [String: Any] = [CBAdvertisementDataLocalNameKey: name]
        if advertisesService {
            advertisement[CBAdvertisementDataServiceUUIDsKey] = [CBUUID(string: profile.primaryServiceUUID)]
        }
        manager.startAdvertising(advertisement)
    }

    /// One second of the scenario: send its reading if the profile is streaming.
    private func tick() {
        let reading = currentReading
        sent = reading
        guard !subscribers.isEmpty else { return }
        send(connection.tick(reading))
    }

    private var currentReading: SimulatedReading {
        scenario.reading(at: Date().timeIntervalSince(scenarioStart), manual: manual)
    }

    private func send(_ frames: [OutgoingFrame]) {
        for frame in frames {
            if frame.characteristicUUID.uppercased() == profile.measurementCharacteristicUUID.uppercased() {
                sentHex = frame.value.map { String(format: "%02X", $0) }.joined(separator: " ")
                decoded = liveDecoder.decode(frame).last
                framesSent += 1
            }
            pending.append(contentsOf: chunks(of: frame))
        }
        flush()
    }

    /// A frame longer than a central's notification size goes out in parts, which every
    /// decoder that needs it reassembles.
    private func chunks(of frame: OutgoingFrame) -> [OutgoingFrame] {
        let limit = max(20, subscribers.values.map(\.maximumUpdateValueLength).min() ?? 20)
        guard frame.value.count > limit else { return [frame] }
        return stride(from: 0, to: frame.value.count, by: limit).map {
            OutgoingFrame(characteristicUUID: frame.characteristicUUID,
                          value: frame.value.subdata(in: $0..<min($0 + limit, frame.value.count)))
        }
    }

    private func flush() {
        while let next = pending.first {
            guard let characteristic = characteristics[Self.key(next.characteristicUUID)] else {
                pending.removeFirst(); continue
            }
            // False means the transmit queue is full; peripheralManagerIsReady calls back.
            guard manager.updateValue(next.value, for: characteristic, onSubscribedCentrals: nil) else { return }
            pending.removeFirst()
        }
    }

    private func note(_ text: String) {
        log.insert(LogLine(text: text), at: 0)
        if log.count > 200 { log.removeLast(log.count - 200) }
    }

    private static func key(_ uuid: String) -> String { CBUUID(string: uuid).uuidString.uppercased() }
}

extension PeripheralSimulator: @preconcurrency CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        isPoweredOn = peripheral.state == .poweredOn
        bluetooth = switch peripheral.state {
        case .poweredOn: "Bluetooth on"
        case .poweredOff: "Bluetooth is off"
        case .unauthorized: "Bluetooth permission denied. Allow it in Settings › Privacy › Bluetooth."
        case .unsupported: "This device cannot act as a Bluetooth peripheral"
        case .resetting: "Bluetooth is resetting"
        default: "Bluetooth state unknown"
        }
        note(bluetooth)
        if isPoweredOn, wantsToRun, !isRunning { start() }
        if !isPoweredOn, isRunning { tearDown() }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error { note("Could not publish service \(service.uuid.uuidString): \(error.localizedDescription)") }
        servicesToAdd -= 1
        if servicesToAdd == 0, isRunning { advertise() }
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        isAdvertising = error == nil
        note(error.map { "Advertising failed: \($0.localizedDescription)" } ?? "Advertising as “\(name)”"
            + (advertisesService ? " with service \(profile.primaryServiceUUID)" : " without its service"))
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        note("Central \(central.identifier.uuidString.prefix(8)) subscribed to \(characteristic.uuid.uuidString)")
        guard Self.key(characteristic.uuid.uuidString) == Self.key(profile.measurementCharacteristicUUID) else { return }
        // A new connection starts the device over: an SP-20 is silent again until it is enabled.
        subscribers[central.identifier] = central
        subscriberCount = subscribers.count
        connection = SimulatorConnection(profile: profile)
        liveDecoder = LiveDecoder(profile: profile, name: name)
        isStreaming = connection.isStreaming
        if !isStreaming { note("Waiting for the start command before sending readings") }
        tick()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        note("Central \(central.identifier.uuidString.prefix(8)) unsubscribed from \(characteristic.uuid.uuidString)")
        guard Self.key(characteristic.uuid.uuidString) == Self.key(profile.measurementCharacteristicUUID) else { return }
        subscribers[central.identifier] = nil
        subscriberCount = subscribers.count
        if subscribers.isEmpty { pending = [] }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard Self.key(request.characteristic.uuid.uuidString) == Self.key(SimulatedProfile.UUIDs.batteryLevel) else {
            peripheral.respond(to: request, withResult: .readNotPermitted)
            return
        }
        guard request.offset == 0 else { peripheral.respond(to: request, withResult: .invalidOffset); return }
        request.value = Data([UInt8(clamping: battery)])
        peripheral.respond(to: request, withResult: .success)
        note("Battery read: \(battery) %")
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        for request in requests {
            guard let value = request.value else { continue }
            let result = connection.received(write: value, on: request.characteristic.uuid.uuidString, current: currentReading)
            note(result.note)
            send(result.frames)
        }
        isStreaming = connection.isStreaming
        if let first = requests.first { peripheral.respond(to: first, withResult: .success) }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        flush()
    }
}
