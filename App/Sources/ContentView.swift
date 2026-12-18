import SensorSimulatorCheck
import SensorSimulatorKit
import SwiftUI

struct ContentView: View {
    @State private var model = PeripheralSimulator()

    var body: some View {
        NavigationStack {
            Form {
                Section { SyntheticBanner() }
                sensorSection
                readingSection
                statusSection
                Section("Log") {
                    ForEach(model.log) { line in
                        HStack(alignment: .firstTextBaseline) {
                            Text(line.time, format: .dateTime.hour().minute().second())
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(line.text).font(.caption)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Sensor Simulator")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(model.isRunning ? "Stop" : "Start") {
                        model.isRunning ? model.stop() : model.start()
                    }
                    .disabled(model.nadirDecoder == nil && !model.isRunning)
                }
            }
        }
        .onChange(of: model.profile) { _, profile in model.name = profile.defaultName }
        #if os(iOS)
        // An iPhone stops advertising its name when the app leaves the screen.
        .onChange(of: model.isRunning) { _, running in UIApplication.shared.isIdleTimerDisabled = running }
        #endif
    }

    private var sensorSection: some View {
        Section {
            Picker("Profile", selection: $model.profile) {
                ForEach(SimulatedProfile.allCases) { Text($0.title).tag($0) }
            }
            Text(model.profile.detail).font(.footnote).foregroundStyle(.secondary)
            LabeledContent("Evidence", value: model.profile.evidence.title)
            LabeledContent("Advertised name") {
                TextField("Advertised name", text: $model.name)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            }
            Toggle("Advertise the service", isOn: $model.advertisesService)
            if let decoder = model.nadirDecoder {
                LabeledContent("Nadir's decoder", value: decoder)
            } else {
                Text("Nadir accepts no decoder for this name. Use the default name.")
                    .foregroundStyle(.red)
            }
            if !model.profile.nameCanSaySimulated {
                Text("Nadir needs this exact product name. Rename the sensor in Nadir to include SIM when you pair it.")
                    .font(.footnote).foregroundStyle(.orange)
            }
        } header: {
            Text("Simulated sensor")
        } footer: {
            Text(model.isRunning ? "Stop to change the profile, name or advertisement." :
                "Without the advertised service, Nadir finds the sensor only by connecting to it, as with some PM100 firmware.")
        }
        .disabled(model.isRunning)
    }

    private var readingSection: some View {
        Section {
            Picker("Scenario", selection: $model.scenario) {
                ForEach(SyntheticScenario.allCases) { Text($0.title).tag($0) }
            }
            if model.scenario == .apneaCycle {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = Int(context.date.timeIntervalSince(model.scenarioStart)) % Int(SyntheticScenario.cycleLength)
                    LabeledContent("Loop position", value: "\(seconds / 60):\(String(format: "%02d", seconds % 60)) of 3:00 (hold 1:00 to 2:30)")
                }
                Button("Restart the loop") { model.restartScenario() }
            }
            if model.scenario == .manual { manualControls }
            Stepper("Battery \(model.battery) %", value: $model.battery, in: 0...100, step: 5)
                .disabled(!model.profile.services.contains { $0.uuid == SimulatedProfile.UUIDs.batteryService })
        } header: {
            Text("Synthetic readings")
        }
    }

    @ViewBuilder private var manualControls: some View {
        Toggle("Finger in or band worn", isOn: $model.manual.contact)
        Stepper("SpO₂ \(model.manual.spo2.map { "\($0) %" } ?? "none")",
                onIncrement: { model.manual.spo2 = min(100, (model.manual.spo2 ?? 69) + 1) },
                onDecrement: { model.manual.spo2 = (model.manual.spo2 ?? 70) <= 70 ? nil : model.manual.spo2! - 1 })
        Stepper("Pulse \(model.manual.pulse.map { "\($0) bpm" } ?? "none")",
                onIncrement: { model.manual.pulse = min(220, (model.manual.pulse ?? 29) + 1) },
                onDecrement: { model.manual.pulse = (model.manual.pulse ?? 30) <= 30 ? nil : model.manual.pulse! - 1 })
    }

    private var statusSection: some View {
        Section("Bluetooth") {
            LabeledContent("Radio", value: model.bluetooth)
            LabeledContent("Advertising", value: model.isAdvertising ? "Yes" : "No")
            LabeledContent("Subscribed centrals", value: "\(model.subscriberCount)")
            if model.subscriberCount > 0 {
                LabeledContent("Streaming", value: model.isStreaming ? "Yes" : waitingText)
            }
            LabeledContent("Sending", value: describe(model.sent))
            if model.framesSent > 0 {
                LabeledContent("Nadir's decoder reads", value: describe(model.decoded))
                LabeledContent("Last frame", value: model.sentHex).font(.caption.monospaced())
                LabeledContent("Frames sent", value: "\(model.framesSent)")
            }
        }
    }

    private var waitingText: String {
        switch model.profile.startup {
        case .afterEnableCommand: "Waiting for the enable command"
        case .perRequest: "Answers each live-reading request"
        case .statusThenActivation: "Waiting for status query and activation"
        case .onSubscribe: "No"
        }
    }

    private func describe(_ reading: SimulatedReading?) -> String {
        guard let reading else { return "Nothing" }
        guard reading.contact else { return "No finger" }
        let parts = [reading.spo2.map { "SpO₂ \($0) %" }, reading.pulse.map { "\($0) bpm" }].compactMap { $0 }
        return parts.isEmpty ? "Searching" : parts.joined(separator: ", ")
    }

    private func describe(_ reading: DecodedReading?) -> String {
        guard let reading else { return "No reading in the last frame" }
        let spo2 = reading.spo2.map { "SpO₂ \(Int($0)) %" }
        let pulse = reading.pulse.map { "\(Int($0)) bpm" }
        let pi = reading.perfusionIndex.map { String(format: "PI %.1f", $0) }
        let rr = reading.rrIntervalsMillis?.first.map { String(format: "RR %.0f ms", $0) }
        let parts = [spo2, pulse, pi, rr].compactMap { $0 }
        return (reading.contact ? "" : "No contact ") + (parts.isEmpty ? "(no values)" : parts.joined(separator: ", "))
    }
}

/// Always on screen: nothing this app sends is a measurement.
struct SyntheticBanner: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text("Synthetic readings").font(.headline)
                Text("This app invents every SpO₂ and pulse value it sends. Sessions recorded with it are not measurements of anyone. Use it only to test Nadir, and delete those sessions afterwards.")
                    .font(.footnote)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}
