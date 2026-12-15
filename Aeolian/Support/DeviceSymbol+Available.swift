import AppKit
import CoreAudio

extension DeviceSymbol {
    /// The sign of a device, read from Core Audio. Some signs are new; older macOS gets the plainer one.
    static func of(_ id: AudioObjectID, isInput: Bool) -> String {
        let scope = isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        let symbol = symbol(
            transport: try? id.read(kAudioDevicePropertyTransportType, initial: UInt32(0)),
            modelUID: try? id.readString(kAudioDevicePropertyModelUID),
            dataSource: try? id.read(kAudioDevicePropertyDataSource, scope: scope, initial: UInt32(0)),
            isInput: isInput)
        let exists = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil) != nil
        return exists ? symbol.name : symbol.fallback
    }
}
