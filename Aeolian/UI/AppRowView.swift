import SwiftUI

struct AppRowView: View {
    static let compactKey = "compactList"

    let app: AudioAppMonitor.ListedApp
    /// A two-way link: the row shows the volume and changes it, but does not own it.
    @Binding var volume: AppVolume

    var isPinned = false
    var onTogglePin: () -> Void = {}
    var isCompact = false
    var compactNameWidth: CGFloat = 110
    var meters: LevelMeters?
    var devices: [OutputDeviceService.Device] = []
    /// The device chosen for this app; nil when it follows the sound output.
    var outputUID: String?
    var outputID: AudioObjectID?
    var onChooseOutput: (String?) -> Void = { _ in }
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            icon
                .overlay {
                    if !app.isPlaying {
                        // Darker, not transparent: white bars must stand out in the light theme too.
                        Color.black.opacity(0.4).mask { icon }
                        PauseBars()
                    }
                }
                // The name says the same, so VoiceOver should not read the icon.
                .accessibilityHidden(true)

            if isCompact {
                name.frame(width: compactNameWidth, alignment: .leading)
                deviceMenu
                bars
                slider
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        name
                        Spacer()
                        deviceMenu
                        bars
                        // As wide as "100%" always, so that the level bars beside it stay in place.
                        Text(Double(1), format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .hidden()
                            .overlay(alignment: .trailing) {
                                Text(Double(volume.gain), format: .percent.precision(.fractionLength(0)))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                    }
                    slider
                }
            }

            Button {
                volume.toggleSound()
            } label: {
                Image(systemName: volume.isSilent ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(volume.isSilent ? .red : .secondary)
                    .frame(width: 20)
            }
            .buttonStyle(.borderless)
            .help(volume.isSilent ? "Turn sound on" : "Turn sound off")
            .accessibilityLabel(volume.isSilent ? "Turn on the sound of \(app.name)" : "Turn off the sound of \(app.name)")
        }
        .accessibilityHint(app.isPlaying ? "" : "Paused")
        .padding(.vertical, isCompact ? 3 : 5)
        .padding(.horizontal, 8)
        .background(.quaternary.opacity(isHovered ? 0.6 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(isPinned ? "Unpin" : "Keep in the list", systemImage: isPinned ? "pin.slash" : "pin", action: onTogglePin)
        }
    }

    private var name: some View {
        HStack(spacing: 4) {
            Text(app.name)
                .lineLimit(1)
                .help(app.name)
            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Pinned")
            }
        }
    }

    /// Shown while the pointer is over the row, or always when the app has a device of its own.
    /// Its place is kept, so nothing moves when it appears.
    private var deviceMenu: some View {
        DeviceMenu(
            devices: devices,
            chosenUID: outputUID,
            currentID: outputID,
            title: "Where \(app.name) plays",
            onChoose: onChooseOutput)
        .opacity(isHovered || outputUID != nil ? 1 : 0)
    }

    @ViewBuilder private var bars: some View {
        // At 0% nothing is heard, so the bars rest as dots.
        LevelBars(row: volume.isSilent ? nil : meters?.levels(of: app.id))
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var slider: some View {
        Slider(value: $volume.slider, in: 0...1) { Text("Volume of \(app.name)") } onEditingChanged: {
            volume.sliderHeld($0)
        }
        .labelsHidden()
        .controlSize(.small)
    }

    private var icon: some View {
        Image(nsImage: app.icon)
            .resizable()
            .frame(width: isCompact ? 18 : 24, height: isCompact ? 18 : 24)
    }
}

/// Thinner than the system's pause sign, so that the app's logo stays recognizable.
private struct PauseBars: View {
    var body: some View {
        HStack(spacing: 2.5) {
            Capsule().frame(width: 1.5, height: 7)
            Capsule().frame(width: 1.5, height: 7)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.7), radius: 0.8)
    }
}

