import CoreAudio
import Foundation

enum AudioError: LocalizedError {
    case coreAudio(operation: String, status: OSStatus)
    case deviceNotReady
    case unsupportedFormat
    case outOfMemory
    case soundLostAfterMuting

    var errorDescription: String? {
        let bundle = AppLanguage.current.bundle
        return switch self {
        case .coreAudio(let operation, let status):
            String(localized: "Core Audio error (\(operation)): \(Self.describe(status))", bundle: bundle)
        case .deviceNotReady:
            String(localized: "The audio device did not start in time", bundle: bundle)
        case .unsupportedFormat:
            String(localized: "Unsupported sound format", bundle: bundle)
        case .outOfMemory:
            String(localized: "Not enough memory", bundle: bundle)
        case .soundLostAfterMuting:
            String(localized: "the sound did not reach Aeolian, so the app plays by itself", bundle: bundle)
        }
    }

    /// Core Audio errors are often four letters packed into a number, such as '!obj'.
    private static func describe(_ status: OSStatus) -> String {
        let code = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        guard bytes.allSatisfy({ (32...126).contains($0) }) else { return "\(status)" }
        return "'\(String(decoding: bytes, as: UTF8.self))'"
    }
}

/// Core Audio reports failures as return codes. This turns a bad one into a Swift error.
func checkStatus(_ status: OSStatus, _ operation: String) throws {
    guard status == noErr else {
        throw AudioError.coreAudio(operation: operation, status: status)
    }
}

/// Everything in Core Audio (the system, devices, processes, taps) is an object with a numeric id,
/// and its state is read through "properties".
extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    private static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// For plain values only (numbers, C structs). Strings have their own method below.
    func read<Value: BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        initial: Value
    ) throws -> Value {
        var address = Self.address(selector, scope)
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        try checkStatus(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "read property")
        return value
    }

    func readString(_ selector: AudioObjectPropertySelector) throws -> String {
        var address = Self.address(selector, kAudioObjectPropertyScopeGlobal)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try checkStatus(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "read string")
        // Core Audio hands us ownership of the string, so we take the retained value.
        return value?.takeRetainedValue() as String? ?? ""
    }

    func readObjectIDs(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var address = Self.address(selector, scope)
        var size: UInt32 = 0
        try checkStatus(AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size), "read list size")
        guard size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: .unknown, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try checkStatus(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &ids), "read list")
        // The list may have become shorter between the two calls.
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    func write<Value: BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        _ value: Value
    ) throws {
        var address = Self.address(selector, scope)
        var value = value
        let size = UInt32(MemoryLayout<Value>.size)
        try checkStatus(AudioObjectSetPropertyData(self, &address, 0, nil, size, &value), "write property")
    }
}
