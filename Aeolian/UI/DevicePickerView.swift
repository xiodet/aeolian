import SwiftUI

struct DevicePickerView: View {
    let output: OutputDeviceService

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(output.devices) { device in
                let isCurrent = device.id == output.currentID
                Button {
                    output.select(device)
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

            HStack(spacing: 8) {
                Slider(value: Binding(
                    get: { output.isMuted == true ? 0 : output.volume ?? 1 },
                    set: { output.moveSlider(to: $0) }), in: 0...1) { Text("Main volume") } onEditingChanged: {
                        output.sliderHeld($0)
                    }
                    .labelsHidden()
                    .disabled(output.volume == nil)

                if output.isMuted != nil {
                    let isSilent = output.isSilent
                    Button {
                        output.toggleSound()
                    } label: {
                        Image(systemName: isSilent ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .foregroundStyle(isSilent ? .red : .secondary)
                            .frame(width: 20)
                    }
                    .buttonStyle(.borderless)
                    .help(isSilent ? "Turn sound on" : "Turn sound off")
                    .accessibilityLabel(isSilent ? "Turn all sound on" : "Turn all sound off")
                }
            }
            if output.volume == nil {
                Text("The volume of this device is changed on the device itself")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
