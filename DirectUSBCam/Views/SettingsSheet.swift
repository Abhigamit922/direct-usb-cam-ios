import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsSheet: View {
    @Binding var settings: AppSettings
    @ObservedObject var storageManager: StorageManager
    @ObservedObject var audioManager: AudioSessionManager
    let isRecording: Bool
    let onDismiss: () -> Void

    @State private var showFolderPicker = false

    var body: some View {
        NavigationView {
            Form {
                Section("Storage Destination") {
                    Picker("Target", selection: $settings.storageMode) {
                        ForEach(StorageMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isRecording)
                    .onChange(of: settings.storageMode) { newMode in
                        storageManager.refreshSpace(mode: newMode)
                    }

                    if settings.storageMode == .externalUSB {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(storageManager.externalFolderName).fontWeight(.semibold)
                                if storageManager.freeBytes >= 0 {
                                    Text("\(Formatters.bytes(storageManager.freeBytes)) free • \(Formatters.remainingTime(freeBytes: storageManager.freeBytes, bitrateMbps: settings.effectiveBitrateMbps())) left")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                } else if let warn = storageManager.warningMessage {
                                    Text(warn).font(.caption).foregroundColor(.orange)
                                }
                            }
                            Spacer()
                            Button("Pick Folder") {
                                showFolderPicker = true
                            }
                            .disabled(isRecording)
                        }
                    } else {
                        Text("Movies saved to Files → On My iPhone → DirectUSBCam (\(Formatters.bytes(storageManager.freeBytes)) free)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Picker("Auto-Split (FAT32)", selection: $settings.autoSplit) {
                        ForEach(AutoSplitOption.allCases) { opt in
                            Text(opt.label).tag(opt)
                        }
                    }
                    .disabled(isRecording)

                    TextField("Filename Prefix", text: $settings.filePrefix)
                        .disabled(isRecording)
                }

                Section("Video") {
                    Picker("Resolution", selection: $settings.resolution) {
                        ForEach(VideoResolutionOption.allCases) { r in
                            Text("\(r.label) (\(r.width)×\(r.height))").tag(r)
                        }
                    }
                    .disabled(isRecording)

                    Picker("Frame Rate", selection: $settings.fps) {
                        Text("24 fps").tag(24)
                        Text("30 fps").tag(30)
                        Text("60 fps").tag(60)
                    }
                    .disabled(isRecording)

                    Picker("Codec", selection: $settings.codec) {
                        ForEach(VideoCodecOption.allCases) { c in
                            Text(c.label).tag(c)
                        }
                    }
                    .disabled(isRecording)

                    Picker("Bitrate (\(settings.effectiveBitrateMbps()) Mbps)", selection: $settings.bitrateMbps) {
                        Text("Auto").tag(0)
                        Text("8 Mbps").tag(8)
                        Text("16 Mbps").tag(16)
                        Text("25 Mbps").tag(25)
                        Text("40 Mbps").tag(40)
                        Text("60 Mbps").tag(60)
                        Text("80 Mbps").tag(80)
                    }
                    .disabled(isRecording)

                    Toggle("Video Stabilization", isOn: $settings.stabilizationEnabled)
                        .disabled(isRecording)
                }

                Section("Audio & Microphone") {
                    Toggle("Mute Audio", isOn: $settings.audioMuted)
                        .disabled(isRecording)
                    if !settings.audioMuted {
                        ForEach(audioManager.availableInputs) { input in
                            Button {
                                audioManager.selectInput(id: input.id)
                            } label: {
                                HStack {
                                    Text(input.shortTag)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.25))
                                        .cornerRadius(4)
                                    Text(input.name).foregroundColor(.primary)
                                    Spacer()
                                    if audioManager.selectedInputID == input.id {
                                        Image(systemName: "checkmark").foregroundColor(.accentColor)
                                    }
                                }
                            }
                            .disabled(isRecording)
                        }
                    }
                }

                Section("Viewfinder Tools") {
                    Picker("Grid", selection: $settings.gridMode) {
                        ForEach(GridMode.allCases) { g in
                            Text(g.label).tag(g)
                        }
                    }
                    Toggle("Mirror Front Preview", isOn: $settings.mirrorFrontPreview)
                    Toggle("Keep Screen On", isOn: $settings.keepScreenOn)
                    Toggle("Live Histogram", isOn: $settings.showHistogram)
                    Toggle("Horizon Level", isOn: $settings.showLevel)
                }
            }
            .navigationTitle("Recording Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                }
            }
            .sheet(isPresented: $showFolderPicker) {
                DocumentFolderPicker { url in
                    storageManager.setExternalFolder(url)
                    settings.storageMode = .externalUSB
                }
            }
        }
    }
}

struct DocumentFolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPick(first)
            }
        }
    }
}
