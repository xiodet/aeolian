import SwiftUI

struct MenuBarView: View {
    let mixer: MixerStore
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Our own window, so that the level bars run only while it is open.
    @State private var window: NSWindow?
    @AppStorage(AppRowView.compactKey) private var isCompact = false
    @State private var tab = WindowTab.output

    private static let privacySettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tab == .output ? "Sound output" : "Microphone")
                    .font(.headline)
                    .contentTransition(.opacity)
                Spacer()
                TabSwitch(tab: $tab)
            }

            Group {
                switch tab {
                case .output:
                    outputSection
                case .microphone:
                    MicrophonePickerView(microphone: mixer.microphone)
                }
            }
            .transition(.opacity)

            Divider()

            // With no Dock icon there is no app menu, so this is the only way to quit.
            HStack {
                Button("Settings…") {
                    openSettings()
                    // Without a Dock icon the window would open behind other apps.
                    NSApplication.shared.activate()
                }
                .keyboardShortcut(",")
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 300)
        // Every time the window opens. `onAppear` may come only the first time.
        .background(WindowReader(window: $window))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            mixer.recheckPermissions()
            mixer.notifications.refreshVolume()
            if let window, notification.object as? NSWindow === window { mixer.showLevels(in: window) }
        }
    }

    /// In the compact list all names take the width of the longest one shown, so the sliders start
    /// in one line without a gap. Very long names are cut.
    private var compactNameWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = mixer.apps.map { app in
            let text = (app.name as NSString).size(withAttributes: [.font: font]).width
            // The pin sign beside the name.
            return text + (mixer.pins.contains(app.bundleID) ? 12 : 0)
        }.max() ?? 0
        return min(ceil(widest), 110)
    }

    @ViewBuilder private var outputSection: some View {
        DevicePickerView(output: mixer.output)

        if mixer.volumeKeys.needsPermission {
            keysRequest
        }

        Divider()

        HStack {
            Text("Apps")
                .font(.headline)
            Spacer()
            Button("Reset app volumes and devices", systemImage: "arrow.counterclockwise") { mixer.resetVolumes() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(!mixer.hasChangedVolumes)
                .help("All apps at 100%, with sound")
        }

        if mixer.apps.isEmpty {
            Text("Nothing has played yet")
                .foregroundStyle(.secondary)
        }
        VStack(spacing: 0) {
            NotificationRowView(
                sounds: mixer.notifications,
                devices: mixer.output.devices,
                isCompact: isCompact,
                compactNameWidth: compactNameWidth)
            ForEach(mixer.apps) { app in
                AppRowView(app: app, volume: Binding(
                    get: { mixer.volume(of: app.bundleID) },
                    set: { mixer.setVolume($0, for: app) }),
                    isPinned: mixer.pins.contains(app.bundleID),
                    onTogglePin: { mixer.togglePin(app) },
                    isCompact: isCompact,
                    compactNameWidth: compactNameWidth,
                    meters: mixer.meters,
                    devices: mixer.output.devices,
                    outputUID: mixer.outputUID(of: app),
                    outputID: mixer.outputID(of: app),
                    onChooseOutput: { mixer.setOutput(uid: $0, for: app) })
                    .transition(.opacity)
            }
        }
        // The rows have their own margins for the highlight, so that the icons stay in line with the rest.
        .padding(.horizontal, -8)
        .padding(.vertical, -5)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: mixer.apps.map(\.id))

        if let notice = mixer.accessNotice {
            accessRequest(notice)
        }
        if let problem = mixer.problem {
            note(Text(problem))
        }
    }

    private func accessRequest(_ notice: AccessNotice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch notice {
            case .needed:
                Label("Access to sound needed", systemImage: "lock.fill")
                    .font(.headline)
                note(Text("Aeolian cannot hear your apps, so it cannot change their volume yet. Turn on Aeolian in the section for screen and system audio recording. Sound is not recorded."))
            case .unheard(let app):
                Label("No sound from \(app) yet", systemImage: "ear")
                    .font(.headline)
                note(Text("If it is silent now, all is well. If you hear it, check that Aeolian is turned on in the section for screen and system audio recording."))
            }
            Link("Open System Settings", destination: Self.privacySettings)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: .rect(cornerRadius: 8))
    }

    private var keysRequest: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Volume keys", systemImage: "keyboard")
                .font(.headline)
            note(Text("The volume keys now change another device. To use them for the device chosen here, allow Aeolian in the Accessibility section. Aeolian does not see what you type."))
            HStack {
                Button("Allow…") { mixer.volumeKeys.askPermission() }
                Button("No, thanks") { mixer.volumeKeys.isEnabled = false }
                    .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: .rect(cornerRadius: 8))
    }

    private func note(_ text: Text) -> some View {
        text
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Finds the window a SwiftUI view lives in.
private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView { Probe(window: $window) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        @Binding var found: NSWindow?

        init(window: Binding<NSWindow?>) {
            _found = window
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found = window
        }
    }
}
