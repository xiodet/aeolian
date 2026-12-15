import SwiftUI

/// A small pale sign of the device something plays on. A click opens the choice of device.
struct DeviceMenu: View {
    let devices: [OutputDeviceService.Device]
    /// Nil: follows the sound output.
    let chosenUID: String?
    let currentID: AudioObjectID?
    let title: LocalizedStringKey
    let onChoose: (String?) -> Void

    var body: some View {
        Menu {
            Picker(title, selection: Binding(get: { chosenUID }, set: onChoose)) {
                Text("Same as sound output").tag(String?.none)
                ForEach(devices) { device in
                    Text(device.name).tag(String?.some(device.uid))
                }
            }
            .pickerStyle(.inline)
        } label: {
            // Pale like the level bars of the apps.
            Image(systemName: devices.first { $0.id == currentID }?.symbol ?? "speaker.wave.2")
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(width: 16)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(title)
    }
}
