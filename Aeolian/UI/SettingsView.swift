import SwiftUI

struct SettingsView: View {
    let mixer: MixerStore
    @Bindable var volumeKeys: VolumeKeys
    @State private var loginItem = LoginItem()
    @State private var isAskingToReset = false
    @State private var isShowingStatistics = false
    @AppStorage(AppRowView.compactKey) private var isCompact = false
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }))
                if loginItem.needsApproval {
                    Text("Now allow Aeolian in System Settings")
                        .foregroundStyle(.secondary)
                    Button("Open System Settings") { loginItem.openSystemSettings() }
                }
                if let problem = loginItem.problem {
                    Text("That did not work: \(problem)")
                        .foregroundStyle(.red)
                }
            }
            Section {
                Toggle("Volume keys change the device chosen in Aeolian", isOn: $volumeKeys.isEnabled)
                if volumeKeys.needsPermission {
                    Button("Allow in System Settings…") { volumeKeys.askPermission() }
                }
            }
            Section {
                Toggle("Compact app list", isOn: $isCompact)
                Button("Reset app volumes…") { isAskingToReset = true }
                    .disabled(!mixer.hasChangedVolumes)
                    .confirmationDialog("Play all apps at full volume?", isPresented: $isAskingToReset) {
                        Button("Reset", role: .destructive) { mixer.resetVolumes() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Muted and quieter apps will play at full volume at once.")
                    }
            }
            Section {
                Picker("Language", selection: $language) {
                    Text("Same as macOS").tag(AppLanguage.system)
                    Divider()
                    ForEach(AppLanguage.allCases.filter { $0 != .system }, id: \.self) { language in
                        Text(verbatim: language.ownName).tag(language)
                    }
                }
            }
            Section {
                Toggle("Send anonymous statistics", isOn: Binding(
                    get: { mixer.statistics.isEnabled },
                    set: { mixer.statistics.isEnabled = $0 }))
                Text("Once a day: the load of Aeolian on the processor and memory, the number of apps it controls, the versions of Aeolian and macOS, the Mac model. No sound, no names of apps or devices.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("What is sent…") { isShowingStatistics = true }
                    .popover(isPresented: $isShowingStatistics) {
                        Text(verbatim: mixer.statistics.reportJSON())
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding()
                    }
            }
            Section {
                LabeledContent("Version", value: Self.version)
                Text("Sound is not recorded or sent anywhere.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            loginItem.refresh()
            volumeKeys.update()
        }
        // The user may have just come back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
            volumeKeys.update()
        }
    }
}
