import CoreAudio
import os

/// Owns everything we create in Core Audio for one tap and guarantees its removal.
/// A class, because only classes and actors have `deinit`, which runs when the owner goes away.
final class TapResources {
    var tapID = AudioObjectID.unknown
    var aggregateID = AudioObjectID.unknown
    var ioProcID: AudioDeviceIOProcID?
    var kernel: OpaquePointer?

    deinit {
        destroy()
    }

    /// Safe to call twice. The order matters: IOProc → aggregate → tap.
    /// The kernel goes last because the IOProc uses it.
    func destroy() {
        if let ioProcID {
            logFailure(AudioDeviceStop(aggregateID, ioProcID), "stop device")
            logFailure(AudioDeviceDestroyIOProcID(aggregateID, ioProcID), "destroy IOProc")
        }
        if aggregateID != .unknown {
            logFailure(AudioHardwareDestroyAggregateDevice(aggregateID), "destroy aggregate device")
        }
        if tapID != .unknown {
            logFailure(AudioHardwareDestroyProcessTap(tapID), "destroy tap")
        }
        if let kernel {
            GainKernelDestroy(kernel)
        }
        ioProcID = nil
        aggregateID = .unknown
        tapID = .unknown
        kernel = nil
    }

    func startDevice() throws {
        try checkStatus(AudioDeviceStart(aggregateID, ioProcID), "start device")
    }

    func stopDevice() {
        guard let ioProcID else { return }
        logFailure(AudioDeviceStop(aggregateID, ioProcID), "stop device")
    }

    /// Cleanup continues after a failure, so that one bad step does not leave the rest behind.
    private func logFailure(_ status: OSStatus, _ operation: String) {
        guard status != noErr else { return }
        Logger.audio.error("Cleanup failed: \(operation, privacy: .public) status=\(status)")
    }
}
