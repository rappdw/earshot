import AppKit
import EarshotCore
import SwiftUI

/// The debug window for step 18. Not part of the shipped feature set.
struct CaptureSpikeView: View {
    @State private var model = CaptureSpikeModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                settings
                devices
                controls
                meters
                toneToggle
                outcome
            }
            .padding(16)
        }
        .frame(minWidth: 560, minHeight: 640)
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
        .task {
            while !Task.isCancelled {
                model.poll()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var settings: some View {
        let bindable = Bindable(model)
        Picker("Mode", selection: bindable.mode) {
            Text("Call").tag(CaptureMode.call)
            Text("In-person").tag(CaptureMode.inPerson)
        }
        .pickerStyle(.segmented)
        .disabled(!model.canChangeSettings)
        if model.mode == .call {
            Picker("Clocking", selection: bindable.clocking) {
                Text("Combined").tag(CaptureClocking.combined)
                Text("Separate").tag(CaptureClocking.separate)
            }
            .pickerStyle(.segmented)
            .disabled(!model.canChangeSettings)
        }
        if model.inputEntries.isEmpty {
            Text("No input devices")
        } else {
            Picker(model.mode == .call ? "Near input" : "Room input", selection: bindable.selectedInputUID) {
                ForEach(model.inputEntries) { entry in
                    Text(entry.label).tag(Optional(entry.uid))
                }
            }
            .disabled(!model.canChangeSettings)
        }
        if model.mode == .call {
            Toggle("Pings played (measure alignment)", isOn: bindable.pingsPlayed)
                .disabled(!model.canChangeSettings)
        }
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Output: \(model.outputName) (information only; Far records all system audio)")
            Text("Microphone permission: \(model.microphonePermission)")
        }
        .font(.callout)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button("Start") { model.start() }
                .disabled(!model.canStart)
            Button("Stop") { model.stop() }
                .disabled(!model.isRecording)
            Text(statusText)
                .monospacedDigit()
        }
    }

    private var statusText: String {
        switch model.state {
        case .idle: return "Ready"
        case .starting: return "Starting. macOS may ask for permission; answer within a minute."
        case .recording:
            let total = Int(model.elapsedSeconds)
            return String(format: "Recording %d:%02d", total / 60, total % 60)
        case .stopping: return "Stopping and checking the files"
        case .finished: return "Finished"
        case .failed(let message): return message
        }
    }

    private var meters: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.mode == .call {
                MeterRow(title: "Near (mic)", level: model.nearLevel)
                MeterRow(title: "Far (system audio)", level: model.farLevel)
            } else {
                MeterRow(title: "Far (room mic)", level: model.farLevel)
            }
            if model.mode == .call, model.clocking == .combined, !model.bufferLevels.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aggregate buffers").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(model.bufferLevels.enumerated()), id: \.offset) { index, level in
                        Text("#\(index) \(Self.format(level.rmsDB)) dBFS")
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    private var toneToggle: some View {
        Toggle("Play test tone", isOn: Binding(get: { model.toneOn }, set: { model.setTone($0) }))
            .disabled(!model.isRecording)
    }

    @ViewBuilder
    private var outcome: some View {
        if case .finished(let result, let folder) = model.state {
            VStack(alignment: .leading, spacing: 10) {
                Text(result.passed ? "PASS" : "FAIL")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(result.passed ? Color.green : Color.red)
                Text(result.reportText)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Button("Copy report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.reportText, forType: .string)
                    }
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    }
                }
            }
        } else if case .failed(let message) = model.state {
            Text(message).foregroundStyle(.red)
        }
    }

    static func format(_ dB: Double) -> String { String(format: "%.0f", dB) }
}

private struct MeterRow: View {
    let title: String
    let level: AudioLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text("\(CaptureSpikeView.format(level.rmsDB)) dBFS")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.secondary.opacity(0.2))
                    Rectangle().fill(Color.accentColor)
                        .frame(width: proxy.size.width * AudioLevel.meterFraction(level.rmsDB))
                }
            }
            .frame(height: 10)
        }
    }
}
