import AppKit
import JigKickCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Group {
                deviceSection
                modeSection
                if model.needsJigKick { jigKickSection }
            }
            .disabled(model.busy)
            startSection
            if !model.log.isEmpty { logSection }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .frame(minHeight: 620, idealHeight: 780, maxHeight: .infinity)
        .alert("Erase \(model.selectedDisk?.id ?? "disk")?", isPresented: $model.confirming) {
            Button("Erase and Create", role: .destructive) { model.start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To boot in the PSP's service mode the card must be reformatted. "
                 + "This erases ALL DATA on \(model.selectedDisk?.title ?? "the selected disk").")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var deviceSection: some View {
        Section {
            HStack {
                Picker("Device", selection: $model.selectedDiskID) {
                    Text("None").tag(String?.none)
                    ForEach(model.disks) { disk in
                        Text(disk.title).tag(Optional(disk.id))
                    }
                }
                Button {
                    model.refreshDisks()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh the device list")
            }
            Text(model.status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if !model.hiddenDisks.isEmpty {
                Text("Hidden: " + model.hiddenDisks.map { "\($0.0.id) (\($0.1))" }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        } header: {
            Text("Memory Stick")
        }
    }

    private var modeSection: some View {
        Section {
            Picker("Install", selection: $model.modeKind) {
                ForEach(ModeKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            switch model.modeKind {
            case .ddc10:
                Toggle("PSP-1000 or early PSP-2000: use the legacy IPL", isOn: $model.legacyIPL)
                HStack {
                    Text(model.ddc10Ready
                         ? "ARK-4 \(Assets.ark4Version) and the 6.61 update are downloaded."
                         : "ARK-4 \(Assets.ark4Version) (40 MB, GitHub) and Sony's 6.61 update (33 MB) are downloaded when you start.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Local 6.61 EBOOT.PBP…") { model.chooseFirmware() }
                        .controlSize(.small)
                }
            case .customMSID:
                HStack {
                    Text(model.msidFile?.path(percentEncoded: false) ?? "No msid.bin chosen")
                        .foregroundStyle(model.msidFile == nil ? .secondary : .primary)
                        .truncationMode(.middle)
                        .lineLimit(1)
                    Spacer()
                    Button("Choose…") { model.chooseMSID() }
                }
            case .adapter:
                HStack(alignment: .center, spacing: 16) {
                    Picker("Adapter", selection: $model.adapter) {
                        ForEach(Adapter.allCases) { Text($0.title).tag($0) }
                    }
                    if let image = NSImage(named: model.adapter.imageName) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 72)
                    }
                }
            case .ddc9:
                Text(model.ddc9Version.map { "DDCv9 \($0) is downloaded." }
                     ?? "The latest DDCv9 release is downloaded from balika011/DC-M33 when you start.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("What to install")
        } footer: {
            Text("DDCv10 works on every PSP-1000, 2000 and 3000. DDCv9 only covers PSP-3000 date codes "
                 + "8C to 9B and some 9C. The date code is on the sticker under the battery.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var jigKickSection: some View {
        Section("JigKick 6.20 files") {
            HStack {
                if model.jigKickReady {
                    Label("jigkick620.zip is ready", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Label("jigkick620.zip is needed", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Spacer()
                if !model.jigKickReady {
                    Button("Download (26 MB)") { model.downloadJigKick() }
                }
                Button("Choose File…") { model.chooseJigKickZip() }
            }
        }
    }

    private var startSection: some View {
        Section {
            HStack {
                Button {
                    model.confirming = true
                } label: {
                    Text("Start Media Creation")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.startBlocker != nil)

                if model.finishedDiskID != nil {
                    Button("Eject") { model.eject() }
                        .controlSize(.large)
                }
            }
            if let download = model.downloadProgress {
                VStack(alignment: .leading, spacing: 4) {
                    if let fraction = download.fraction {
                        ProgressView(value: fraction)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    Text("Downloading \(download.name): \(download.sizeText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } else if model.busy {
                ProgressView().progressViewStyle(.linear)
            } else if let blocker = model.startBlocker {
                Text(blocker).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var logSection: some View {
        Section("Log") {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(line.hasPrefix("Error") ? .red : .primary)
                            .textSelection(.enabled)
                            .id(index)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            .frame(height: 160)
            .onChange(of: model.log.count) { _, count in
                if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
            }
            }
        }
    }
}
