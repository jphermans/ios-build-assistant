import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac display awake while a long AI app-creation/edit/fix request is
/// running, using an IOKit power assertion (no display sleep). Calls are
/// reference-counted so nested/overlapping runs release the assertion only
/// when the last run finishes, fails, or is cancelled.
enum ScreenAwake {
    private static let lock = NSLock()
    private static var assertionID: IOPMAssertionID = 0
    private static var depth = 0

    static func begin(reason: String = "iOS Build Assistant is creating an iOS app") {
        lock.lock()
        defer { lock.unlock() }
        depth += 1
        guard assertionID == 0 else { return }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        if result == kIOReturnSuccess {
            assertionID = id
        }
    }

    static func end() {
        lock.lock()
        defer { lock.unlock() }
        depth = max(0, depth - 1)
        guard depth == 0, assertionID != 0 else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
    }

    static var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return assertionID != 0
    }
}
