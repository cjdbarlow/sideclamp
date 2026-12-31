import Foundation
import IOKit

// Watches USB for an iPad being plugged in or unplugged
// Uses IOKit notifications, so there is no polling required
final class USBWatcher {
    // Called on the main queue with the new state whenever it changes.
    var onChange: ((Bool) -> Void)?

    // Models of iPad to treat as if they were not plugged in.
    var ignoredModels = Set<String>()

    var iPadAttached: Bool { !attachedModels.isEmpty }

    // True when the only iPads plugged in are ignored ones.
    var onlyIgnoredAttached: Bool { !attachedIPads.isEmpty && !iPadAttached }

    // Models of the iPads currently attached, such as "iPad8,12", leaving out ignored ones.
    var attachedModels: [String] { attachedIPads.values.filter { !ignoredModels.contains($0) } }

    // Registry IDs of the iPads currently attached, with the model of each. Tracking IDs means an unplug
    // can be recognised without reading properties from a device that has gone.
    private var attachedIPads = [UInt64: String]()

    // Starts watching. iPads already plugged in are picked up before this returns.
    func start() {
        let port = IONotificationPortCreate(kIOMainPortDefault)
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        let context = Unmanaged.passUnretained(self).toOpaque()

        var attachedIterator: io_iterator_t = 0
        let attachedResult = IOServiceAddMatchingNotification(
            port,
            kIOFirstMatchNotification,
            IOServiceMatching("IOUSBHostDevice"),
            { context, iterator in
                Unmanaged<USBWatcher>.fromOpaque(context!).takeUnretainedValue().handle(iterator, attached: true)
            },
            context,
            &attachedIterator
        )
        if attachedResult != KERN_SUCCESS {
            NSLog("Sideclamp: cannot watch for USB devices being plugged in (IOKit error %d)", attachedResult)
        }
        // The notification only arms once its iterator has been emptied.
        handle(attachedIterator, attached: true)

        var removedIterator: io_iterator_t = 0
        let removedResult = IOServiceAddMatchingNotification(
            port,
            kIOTerminatedNotification,
            IOServiceMatching("IOUSBHostDevice"),
            { context, iterator in
                Unmanaged<USBWatcher>.fromOpaque(context!).takeUnretainedValue().handle(iterator, attached: false)
            },
            context,
            &removedIterator
        )
        if removedResult != KERN_SUCCESS {
            NSLog("Sideclamp: cannot watch for USB devices being unplugged (IOKit error %d)", removedResult)
        }
        handle(removedIterator, attached: false)
    }

    private func handle(_ iterator: io_iterator_t, attached: Bool) {
        let before = iPadAttached
        while true {
            let device = IOIteratorNext(iterator)
            if device == 0 { break }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(device, &id)
            if attached {
                if isIPad(device) { attachedIPads[id] = model(of: device) }
            } else {
                attachedIPads[id] = nil
            }
            IOObjectRelease(device)
        }
        if iPadAttached != before { onChange?(iPadAttached) }
    }

    // An iPad reports Apple's USB vendor ID (0x05AC) and the product name "iPad".
    private func isIPad(_ device: io_service_t) -> Bool {
        let vendor = property("idVendor", of: device) as? Int
        let name = property("USB Product Name", of: device) as? String
        return vendor == 0x05AC && name?.contains("iPad") == true
    }

    // An iPad reports its model as its USB device version number, one byte each side of the comma
    // The digits are read as hex, e.g. 0x0812 is "iPad8,12"
    // Apple does not document this. `--status` prints the result so it can be checked.
    private func model(of device: io_service_t) -> String {
        guard let version = property("bcdDevice", of: device) as? Int else { return "unknown model" }
        let major = String(version >> 8, radix: 16)
        let minor = String(version & 0xFF, radix: 16)
        return "iPad\(major),\(minor)"
    }

    private func property(_ key: String, of device: io_service_t) -> Any? {
        IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
