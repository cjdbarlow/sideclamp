import AppKit

// `Sideclamp --status` prints what the app can see and exits, for troubleshooting.
if CommandLine.arguments.contains("--status") {
    let usb = USBWatcher()
    usb.start()
    // Give the Sidecar service a moment to answer before reading its lists.
    _ = Sidecar.availableDevices
    RunLoop.main.run(until: Date().addingTimeInterval(2))
    print("iPad on USB:              \(usb.iPadAttached) \(usb.attachedModels)")
    print("Sidecar framework loaded: \(Sidecar.isAvailable)")
    print("Sidecar devices available: \(Sidecar.availableDevices.map { "\(Sidecar.name(of: $0)) (\(Sidecar.model(of: $0) ?? "unknown model"))" })")
    print("Sidecar devices connected: \(Sidecar.connectedDevices.map(Sidecar.name(of:)))")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Menu bar only: no Dock icon, no main window.
app.setActivationPolicy(.accessory)
app.run()
