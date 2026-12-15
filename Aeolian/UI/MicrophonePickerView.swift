import SwiftUI

struct MicrophonePickerView: View {
    let microphone: MicrophoneService

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(microphone.devices) { device in
                let isCurrent = device.id == microphone.currentID
                Button {
                    microphone.select(device)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: device.symbol)
                            .frame(width: 24)
                        Text(device.name)
                            .lineLimit(1)
                        Spacer()
                        if isCurrent { Image(systemName: "checkmark") }
                    }
                    // Makes the empty space in the row clickable too.
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }

            if let volume = microphone.volume {
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { volume }, set: { microphone.setVolume($0) }), in: 0...1) {
                        Text("Microphone level")
                    }
                    .labelsHidden()
                    Image(systemName: "mic.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
