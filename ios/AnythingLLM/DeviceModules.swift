import Foundation
import UIKit
import os

/// Keeps the screen on while a reply or download is running. See src/utils/keepAwake.ts.
@objc(KeepAwakeModule)
final class KeepAwakeModule: NSObject {
  @objc static func requiresMainQueueSetup() -> Bool { false }

  @objc func activate() {
    DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = true }
  }

  @objc func deactivate() {
    DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
  }
}

/// Whether the phone is locked. See src/utils/screenLock.ts.
@objc(ScreenLockModule)
final class ScreenLockModule: NSObject {
  @objc static func requiresMainQueueSetup() -> Bool { false }

  /// iOS has no lock API. Protected files become unavailable shortly after locking, if the phone has a passcode.
  @objc(isLocked:rejecter:)
  func isLocked(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    DispatchQueue.main.async { resolve(!UIApplication.shared.isProtectedDataAvailable) }
  }
}

/// CPU and memory figures used to set up on-device models.
@objc(DeviceInfoModule)
final class DeviceInfoModule: NSObject {
  @objc static func requiresMainQueueSetup() -> Bool { false }

  @objc(getCPUInfo:rejecter:)
  func getCPUInfo(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    resolve(["cores": ProcessInfo.processInfo.activeProcessorCount])
  }

  /// `available` is what this app may still allocate before iOS ends it, which is less than the free memory.
  @objc(getMemoryInfo:rejecter:)
  func getMemoryInfo(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    let available = os_proc_available_memory()
    // Not reported in the simulator. Without a number JS skips its low memory warning.
    guard available > 0 else { return resolve(nil) }
    resolve(["total": Double(ProcessInfo.processInfo.physicalMemory), "available": Double(available), "lowMemory": false])
  }
}
