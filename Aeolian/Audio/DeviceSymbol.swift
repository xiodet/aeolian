import CoreAudio

/// Which SF Symbol shows a sound device. Pure logic, so it can be tested.
enum DeviceSymbol {
    /// Apple's own product numbers of headphones, as Bluetooth reports them. Apple does not publish
    /// them; these are the known ones. Unknown models get a sign by their connection.
    private static let appleModels: [UInt16: String] = [
        0x2002: "airpods", 0x200F: "airpods",
        0x2013: "airpods.gen3", 0x2019: "airpods.gen3", 0x201B: "airpods.gen3",
        0x200E: "airpodspro", 0x2014: "airpodspro", 0x2024: "airpodspro", 0x2027: "airpodspro",
        0x200A: "airpodsmax", 0x201F: "airpodsmax",
        // Beats over the head.
        0x2006: "beats.headphones", 0x2009: "beats.headphones", 0x200C: "beats.headphones",
        0x2017: "beats.headphones", 0x2025: "beats.headphones",
        // Beats in the ear.
        0x2003: "beats.earphones", 0x2005: "beats.earphones", 0x200B: "beats.earphones",
        0x200D: "beats.earphones", 0x2010: "beats.earphones", 0x2011: "beats.earphones",
        0x2012: "beats.earphones", 0x2016: "beats.earphones",
    ]

    /// Apple's number among Bluetooth makers, in the model id macOS gives: "2024 4c".
    private static let appleVendor = "4c"

    /// The symbol and, for symbols missing in older macOS, a plainer one to use instead.
    static func symbol(transport: UInt32?, modelUID: String?, dataSource: UInt32?, isInput: Bool) -> (name: String, fallback: String) {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return (appleModel(modelUID) ?? "headphones", "headphones")
        case kAudioDeviceTransportTypeBuiltIn:
            // Headphones plugged into the Mac's own jack.
            if dataSource == headphonesSource { return ("earpods", "headphones") }
            return ("laptopcomputer", "laptopcomputer")
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return ("display", "display")
        case kAudioDeviceTransportTypeAirPlay:
            return ("airplayaudio", "airplayaudio")
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            return ("iphone", "iphone")
        case kAudioDeviceTransportTypeUSB:
            // Apple's own USB sound devices are EarPods and headphone adapters: wired earphones.
            if isAppleUSB(modelUID) { return ("earpods", "headphones") }
            return isInput ? ("mic", "mic") : ("headphones", "headphones")
        default:
            return isInput ? ("mic", "mic") : ("hifispeaker", "hifispeaker")
        }
    }

    /// The data source of the built-in output while headphones are plugged in: 'hdpn'.
    static let headphonesSource: UInt32 = 0x6864_706E

    /// USB devices give their model as "name:vendor:product", for EarPods "EarPods:05AC:110B".
    private static func isAppleUSB(_ modelUID: String?) -> Bool {
        let parts = modelUID?.split(separator: ":") ?? []
        return parts.count >= 3 && parts[parts.count - 2].uppercased() == "05AC"
    }

    private static func appleModel(_ modelUID: String?) -> String? {
        let parts = modelUID?.lowercased().split(separator: " ") ?? []
        guard parts.count == 2, parts[1] == appleVendor, let product = UInt16(parts[0], radix: 16) else { return nil }
        return appleModels[product]
    }
}
