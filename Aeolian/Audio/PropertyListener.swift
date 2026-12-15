import CoreAudio

/// Calls `onChange` on the main thread when a property of a Core Audio object changes.
/// Stops listening when it is released, so keep it as long as you need the updates.
@MainActor
final class PropertyListener {
    private let objectID: AudioObjectID
    private var address: AudioObjectPropertyAddress
    /// Kept, because Core Audio removes a listener only when given the very same block.
    private let block: AudioObjectPropertyListenerBlock

    init(
        _ objectID: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        onChange: @escaping @MainActor () -> Void
    ) throws {
        self.objectID = objectID
        address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: element)
        block = { _, _ in
            // We ask for the main queue below, so this is already the main thread.
            MainActor.assumeIsolated { onChange() }
        }
        try checkStatus(AudioObjectAddPropertyListenerBlock(objectID, &address, .main, block), "add listener")
    }

    isolated deinit {
        // Fails harmlessly when the object is already gone, for example after its process quit.
        AudioObjectRemovePropertyListenerBlock(objectID, &address, .main, block)
    }
}
