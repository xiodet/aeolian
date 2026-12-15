import os

extension Logger {
    /// Never use it on the real-time audio thread.
    static let audio = Logger(subsystem: "io.github.xiodet.aeolian", category: "audio")
    static let keys = Logger(subsystem: "io.github.xiodet.aeolian", category: "keys")
}
