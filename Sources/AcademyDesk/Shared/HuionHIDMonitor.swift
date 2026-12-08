import Foundation
import IOKit.hid

public struct HuionPenSnapshot: Equatable, Sendable {
    public var inRange: Bool = false
    public var tipContact: Bool = false
    public var lowerButton: Bool = false
    public var upperButton: Bool = false
    public var hasValidReport: Bool = false
}

/// Shared IOKit HID monitor for Huion Inspiroy 2L (0x256c:0x0068, usage page 0xFF00/0x01, report 8).
/// Opens cleanly without seizing the driver and feeds both InfiniteCanvasView and AcademyTabsViewController.
@MainActor
final class HuionHIDMonitor {
    static let shared = HuionHIDMonitor()

    private(set) var snapshot = HuionPenSnapshot()
    private var listeners: [UUID: (HuionPenSnapshot) -> Void] = [:]
    private var manager: IOHIDManager?
    /// Filtered directly inside the main-runloop HID callback so steady 250Hz hover/draw packets
    /// never spawn 250 redundant MainActor Tasks per second when button/contact flags haven't changed!
    private nonisolated(unsafe) var lastRawFlags: UInt8 = 0xFF

    private init() {
        start()
    }

    @discardableResult
    func addListener(_ handler: @escaping (HuionPenSnapshot) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = handler
        return id
    }

    func removeListener(_ id: UUID) {
        listeners.removeValue(forKey: id)
    }

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        let match: [String: Any] = [
            kIOHIDVendorIDKey as String: 0x256c,
            kIOHIDProductIDKey as String: 0x0068,
            kIOHIDPrimaryUsagePageKey as String: 0xff00,
            kIOHIDPrimaryUsageKey as String: 0x01
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputReportCallback(mgr, { ctx, result, _, type, reportID, bytes, length in
            guard let ctx, result == kIOReturnSuccess, type == kIOHIDReportTypeInput else { return }
            guard reportID == 8, length == 12, bytes[0] == 8 else { return }
            let flags = bytes[1]
            guard (flags & 0xf0) == 0x80 || flags == 0 else { return }
            let monitor = Unmanaged<HuionHIDMonitor>.fromOpaque(ctx).takeUnretainedValue()
            let masked = flags & 0x87
            if masked == monitor.lastRawFlags { return }
            monitor.lastRawFlags = masked
            let inRange = (masked & 0x80) != 0
            let tip = (masked & 0x01) != 0
            let lower = (masked & 0x02) != 0
            let upper = (masked & 0x04) != 0
            Task { @MainActor in
                monitor.update(inRange: inRange, tip: tip, lower: lower, upper: upper)
            }
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, _ in
            guard let ctx else { return }
            let monitor = Unmanaged<HuionHIDMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                monitor.resetDevice()
            }
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let status = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if status == kIOReturnSuccess {
            self.manager = mgr
        } else {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        }
    }

    private func update(inRange: Bool, tip: Bool, lower: Bool, upper: Bool) {
        let next = HuionPenSnapshot(
            inRange: inRange,
            tipContact: tip,
            lowerButton: lower,
            upperButton: upper,
            hasValidReport: true
        )
        if next != snapshot {
            snapshot = next
            for handler in listeners.values {
                handler(next)
            }
        }
    }

    private func resetDevice() {
        lastRawFlags = 0xFF
        snapshot = HuionPenSnapshot()
        for handler in listeners.values {
            handler(snapshot)
        }
    }
}
