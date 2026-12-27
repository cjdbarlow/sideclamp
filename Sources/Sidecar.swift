import Foundation

// Wrapper around Apple's private SidecarCore framework
// There is no public API for starting Sidecar, so the SidecarDisplayManager class is looked up by name at runtime
// If Apple renames or removes it in a macOS update, `isAvailable` becomes false and the device lists come back empty rather than crashing.
enum Sidecar {
    private static let manager: NSObject? = {
        guard
            dlopen("/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore", RTLD_NOW) != nil,
            let managerClass = NSClassFromString("SidecarDisplayManager") as? NSObject.Type,
            managerClass.responds(to: Selector(("sharedManager"))),
            let shared = managerClass.perform(Selector(("sharedManager")))
        else { return nil }
        return shared.takeUnretainedValue() as? NSObject
    }()

    // Sidecar's transport value for a cable-only connection. With it, Sidecar
    // returns an error for an iPad that is not on a cable instead of connecting
    // to it over Wi-Fi.
    private static let wiredTransport = 2

    private static let unavailableError = NSError(
        domain: "Sideclamp",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Sidecar framework not available on this macOS version"]
    )

    static var isAvailable: Bool { manager != nil }

    // Devices Sidecar could connect to right now (wired or wireless).
    static var availableDevices: [NSObject] { deviceList("devices") }

    // Devices currently in use as a Sidecar display.
    static var connectedDevices: [NSObject] { deviceList("connectedDevices") }

    static func name(of device: NSObject) -> String {
        guard device.responds(to: Selector(("name"))) else { return "iPad" }
        return device.value(forKey: "name") as? String ?? "iPad"
    }

    // The device's model, such as "iPad8,12", or nil if Sidecar does not say.
    static func model(of device: NSObject) -> String? {
        guard device.responds(to: Selector(("model"))) else { return nil }
        return device.value(forKey: "model") as? String
    }

    // Starts Sidecar on `device` over the cable only.
    static func connectWired(to device: NSObject, completion: @escaping (Error?) -> Void) {
        let selector = Selector(("connectToDevice:withConfig:completion:"))
        guard
            let manager,
            manager.responds(to: selector),
            let configClass = NSClassFromString("SidecarDisplayConfig") as? NSObject.Type,
            configClass.instancesRespond(to: Selector(("setTransport:")))
        else {
            completion(unavailableError)
            return
        }
        let config = configClass.init()
        config.setValue(wiredTransport, forKey: "transport")

        // perform() passes at most two arguments and this method takes three,
        // so look up the method's implementation and call it as a C function.
        typealias ConnectFunction = @convention(c) (NSObject, Selector, NSObject, NSObject, AnyObject) -> Void
        let connect = unsafeBitCast(manager.method(for: selector), to: ConnectFunction.self)
        connect(manager, selector, device, config, mainQueueBlock(completion))
    }

    static func disconnect(from device: NSObject, completion: @escaping (Error?) -> Void) {
        let selector = Selector(("disconnectFromDevice:completion:"))
        guard let manager, manager.responds(to: selector) else {
            completion(unavailableError)
            return
        }
        _ = manager.perform(selector, with: device, with: mainQueueBlock(completion))
    }

    private static func deviceList(_ key: String) -> [NSObject] {
        guard let manager, manager.responds(to: Selector(key)) else { return [] }
        return manager.value(forKey: key) as? [NSObject] ?? []
    }

    // Wraps `completion` as the Objective-C block that connect and disconnect
    // expect. Sidecar calls the block on a background queue, so hop to the main
    // queue before reporting.
    private static func mainQueueBlock(_ completion: @escaping (Error?) -> Void) -> AnyObject {
        let block: @convention(block) (NSError?) -> Void = { error in
            DispatchQueue.main.async { completion(error) }
        }
        return unsafeBitCast(block, to: AnyObject.self)
    }
}
