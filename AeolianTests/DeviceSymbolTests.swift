import CoreAudio
import Testing

struct DeviceSymbolTests {
    let bluetooth = kAudioDeviceTransportTypeBluetooth

    @Test func appleHeadphonesAreKnownByTheirModel() {
        #expect(DeviceSymbol.symbol(transport: bluetooth, modelUID: "2024 4c", dataSource: nil, isInput: false).name == "airpodspro")
        #expect(DeviceSymbol.symbol(transport: bluetooth, modelUID: "200a 4c", dataSource: nil, isInput: false).name == "airpodsmax")
        #expect(DeviceSymbol.symbol(transport: bluetooth, modelUID: "200F 4C", dataSource: nil, isInput: true).name == "airpods")
    }

    @Test func otherBluetoothDevicesAreHeadphones() {
        // An unknown Apple model, and a model of another maker with the same number.
        #expect(DeviceSymbol.symbol(transport: bluetooth, modelUID: "2fff 4c", dataSource: nil, isInput: false).name == "headphones")
        #expect(DeviceSymbol.symbol(transport: bluetooth, modelUID: "2024 76", dataSource: nil, isInput: false).name == "headphones")
        #expect(DeviceSymbol.symbol(transport: bluetooth, modelUID: nil, dataSource: nil, isInput: false).name == "headphones")
    }

    @Test func headphonesInTheJackDifferFromTheSpeakers() {
        let builtIn = kAudioDeviceTransportTypeBuiltIn
        #expect(DeviceSymbol.symbol(transport: builtIn, modelUID: "Speaker", dataSource: DeviceSymbol.headphonesSource, isInput: false).name == "earpods")
        // 'ispk', the speakers.
        #expect(DeviceSymbol.symbol(transport: builtIn, modelUID: "Speaker", dataSource: 0x6973_706B, isInput: false).name == "laptopcomputer")
    }

    @Test func otherConnectionsHaveTheirOwnSigns() {
        #expect(DeviceSymbol.symbol(transport: kAudioDeviceTransportTypeHDMI, modelUID: nil, dataSource: nil, isInput: false).name == "display")
        #expect(DeviceSymbol.symbol(transport: kAudioDeviceTransportTypeContinuityCaptureWireless, modelUID: nil, dataSource: nil, isInput: true).name == "iphone")
        #expect(DeviceSymbol.symbol(transport: kAudioDeviceTransportTypeUSB, modelUID: nil, dataSource: nil, isInput: true).name == "mic")
    }

    @Test func appleUSBDevicesAreWiredEarphones() {
        let usb = kAudioDeviceTransportTypeUSB
        // EarPods with USB-C, as macOS gives them on mm's Mac, for sound and for the microphone.
        #expect(DeviceSymbol.symbol(transport: usb, modelUID: "EarPods:05AC:110B", dataSource: nil, isInput: false).name == "earpods")
        #expect(DeviceSymbol.symbol(transport: usb, modelUID: "EarPods:05AC:110B", dataSource: nil, isInput: true).name == "earpods")
        #expect(DeviceSymbol.symbol(transport: usb, modelUID: "Scarlett 2i2:1235:8210", dataSource: nil, isInput: false).name == "headphones")
    }
}
