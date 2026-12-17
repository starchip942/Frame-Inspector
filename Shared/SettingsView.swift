import SwiftUI

struct SettingsView: View {
    @AppStorage(AppSettings.metadataModeKey, store: AppSettings.defaults)
    private var modeRaw: String = MetadataMode.wipe.rawValue
    @Environment(\.dismiss) private var dismiss

    private var mode: MetadataMode { MetadataMode(rawValue: modeRaw) ?? .wipe }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Saved pictures", selection: $modeRaw) {
                        ForEach(MetadataMode.allCases) { option in
                            Text(option.title).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Saved pictures")
                } footer: {
                    Text(mode.detail)
                }

                Section {
                    Text("Frames are always saved at the video's full original resolution, as lossless PNG pictures.")
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Quality")
                }

                Section {
                    shortcut("← →", "Move 1 frame")
                    shortcut("⇧ ← →", "Move 10 frames")
                    shortcut("Space", "Play / pause")
                    shortcut("Return or ⌘S", "Save frame")
                    shortcut("⌘+  ⌘−  ⌘0", "Zoom in / out / fit")
                    shortcut("Pinch, two-finger drag", "Zoom and move around")
                    shortcut("Drag timeline", "Scrub through frames")
                    shortcut("Pinch timeline", "Finer / coarser scrubbing")
                    shortcut("Double-tap", "Zoom in / back to fit")
                    shortcut("[  ]", "Rotate 15° left / right")
                    shortcut("Pencil double-tap", "Next frame")
                    shortcut("Pencil squeeze", "Save frame")
                } header: {
                    Text("Shortcuts")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func shortcut(_ keys: String, _ action: String) -> some View {
        HStack {
            Text(action)
            Spacer()
            Text(keys).foregroundStyle(.secondary).font(.callout.monospaced())
        }
    }
}
