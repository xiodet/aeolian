import SwiftUI

/// Notification and alert sounds of macOS, shown as one more row among the apps: their volume and
/// where they play.
struct NotificationRowView: View {
    let sounds: NotificationSounds
    let devices: [OutputDeviceService.Device]
    var isCompact = false
    var compactNameWidth: CGFloat = 110
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            icon
            if isCompact {
                name.frame(width: compactNameWidth, alignment: .leading)
                devicePicker
                slider
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        name
                        Spacer()
                        devicePicker
                        // As wide as "100%" always, like in the app rows.
                        Text(Double(1), format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .hidden()
                            .overlay(alignment: .trailing) {
                                Text(Double(sounds.volume ?? 0) / 100, format: .percent.precision(.fractionLength(0)))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                    }
                    slider
                }
            }

            let isSilent = sounds.volume == 0
            Button {
                sounds.toggleSound()
            } label: {
                Image(systemName: isSilent ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(isSilent ? .red : .secondary)
                    .frame(width: 20)
            }
            .buttonStyle(.borderless)
            .disabled(sounds.volume == nil)
            .help(isSilent ? "Turn notification sounds on" : "Turn notification sounds off")
            .accessibilityLabel(isSilent ? "Turn notification sounds on" : "Turn notification sounds off")
        }
        .padding(.vertical, isCompact ? 3 : 5)
        .padding(.horizontal, 8)
        .background(.quaternary.opacity(isHovered ? 0.6 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
    }

    /// Looks like an app icon, so the row reads as one more sound source. App icons leave a margin
    /// inside their frame, hence the smaller tile in the same frame.
    private var icon: some View {
        let frame: CGFloat = isCompact ? 18 : 24
        let size = frame * 0.8
        return RoundedRectangle(cornerRadius: size * 0.26)
            .fill(.white.opacity(0.12))
            .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "bell.fill")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(width: frame, height: frame)
            .accessibilityHidden(true)
    }

    private var name: some View {
        Text("Notifications").lineLimit(1)
    }

    private var slider: some View {
        Slider(value: Binding(
            get: { Double(sounds.volume ?? 0) },
            set: { sounds.setVolume(Int($0.rounded())) }), in: 0...100) {
                Text("Notification volume")
            } onEditingChanged: { sounds.sliderHeld($0) }
            .labelsHidden()
            .controlSize(.small)
            .disabled(sounds.volume == nil)
    }

    /// Shown while the pointer is over the row, or always when the sounds have a device of their own.
    private var devicePicker: some View {
        DeviceMenu(
            devices: devices,
            chosenUID: sounds.chosenUID,
            currentID: sounds.currentID,
            title: "Where notification sounds play",
            onChoose: sounds.choose)
        .opacity(isHovered || sounds.chosenUID != nil ? 1 : 0)
    }
}
