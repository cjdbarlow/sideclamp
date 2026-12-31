import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let usb = USBWatcher()

    // How long to keep trying in seconds after one of the three triggers is triggered, and how often
    // Gives time for the ipad to be detectd after boot
    private let attemptWindow: TimeInterval = 60
    private let retryInterval: TimeInterval = 3

    // How long to wait in seconds for Sidecar to answer a connect call before giving up on that call and making another.
    private let callTimeout: TimeInterval = 30

    // How long in seconds after the mac wakes to trust the "Connected" property (which may be a hangover from the status before it went to sleep)
    private let wakeSettleTime: TimeInterval = 10

    // Non-nil while a connection attempt is in progress.
    private var deadline: Date?
    private var retryTimer: Timer?
    // When the connect call that Sidecar has not answered yet was made.
    private var callStarted: Date?
    // The iPad that call was for.
    private var callDevice: NSObject?
    private var believeConnectedFrom = Date.distantPast
    private var callCount = 0
    private var lastError: String?

    private var autoConnect: Bool {
        get { UserDefaults.standard.bool(forKey: "autoConnect") }
        set { UserDefaults.standard.set(newValue, forKey: "autoConnect") }
    }

    // iPads to never connect to: the name of each, by model.
    // Goes by model because that is all USB and Sidecar both report, so it covers every iPad of that model.
    private var neverConnect: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "neverConnect") as? [String: String] ?? [:] }
        set {
            UserDefaults.standard.set(newValue, forKey: "neverConnect")
            usb.ignoredModels = Set(newValue.keys)
        }
    }

    // Setup ----

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["autoConnect": true])

        statusItem.button?.image = NSImage(systemSymbolName: "ipad.landscape", accessibilityDescription: "Sideclamp")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Trigger 1: the iPad is plugged in (also fires at launch if already plugged in).
        usb.onChange = { [weak self] attached in
            guard let self else { return }
            if attached {
                connectIfPluggedIn()
            } else {
                lastError = nil
                stopConnecting()
            }
        }
        usb.ignoredModels = Set(neverConnect.keys)
        usb.start()

        // Triggers 2 and 3: the Mac wakes from sleep, or the screen is unlocked.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(connectAfterWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        // macOS holds distributed notifications back from an app that is not
        // frontmost unless immediate delivery is asked for
        // // A menu bar app is never frontmost.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(connectAfterWake(_:)),
            name: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    // Connecting ----

    // Sidecar is only started in response to a trigger
    private func connectIfPluggedIn() {
        guard autoConnect, usb.iPadAttached else { return }
        startConnecting()
    }

    @objc private func connectAfterWake(_ notification: Notification) {
        guard autoConnect, usb.iPadAttached else { return }
        believeConnectedFrom = Date().addingTimeInterval(wakeSettleTime)
        startConnecting()
    }

    private func startConnecting() {
        lastError = nil
        deadline = Date().addingTimeInterval(attemptWindow)
        if retryTimer == nil { attemptConnection() }
    }

    private func stopConnecting() {
        deadline = nil
        retryTimer?.invalidate()
        retryTimer = nil
    }

    // Runs every `retryInterval` while an attempt is in progress.
    @objc private func attemptConnection() {
        retryTimer = nil
        guard let deadline else { return }

        if !Sidecar.connectedDevices.isEmpty {
            if Date() < believeConnectedFrom {
                scheduleRetry()
                return
            }
            // Connected, so the answer to any outstanding call no longer matters.
            callStarted = nil
            lastError = nil
            stopConnecting()
            return
        }

        if let callStarted {
            if Date().timeIntervalSince(callStarted) < callTimeout {
                scheduleRetry()
                return
            }
            // Sidecar never answered. Give up on that call so another can be made.
            self.callStarted = nil
            lastError = "Sidecar did not respond"
            // Sidecar holds the unanswered call open until it is told to disconnect.
            if let callDevice {
                NSLog("Sideclamp: no answer from Sidecar, cancelling the call")
                Sidecar.disconnect(from: callDevice) { error in
                    if let error { NSLog("Sideclamp: cancel failed: %@", String(describing: error)) }
                }
            }
            scheduleRetry()
            return
        }

        if Date() > deadline {
            lastError = lastError ?? "the iPad did not appear in Sidecar's device list"
            stopConnecting()
            return
        }

        // Sidecar's list can include iPads that are only in Wi-Fi range
        // Only try the ones whose model matches an iPad on the cable.
        let pluggedInModels = usb.attachedModels
        let devices = Sidecar.availableDevices.filter { device in
            pluggedInModels.contains { $0 == Sidecar.model(of: device) }
        }
        if devices.isEmpty {
            scheduleRetry()
            return
        }

        // Two iPads of the same model cannot be told apart, so take them in turn until the one on the cable is reached.
        let device = devices[callCount % devices.count]
        callCount += 1
        let started = Date()
        callStarted = started
        callDevice = device
        Sidecar.connectWired(to: device) { [self] error in
            // Ignore the answer to a call that was already given up on.
            guard callStarted == started else { return }
            callStarted = nil

            // `self.deadline` is the current value; plain `deadline` here would be
            // the copy taken when this attempt started.
            if self.deadline == nil {
                // The attempt was stopped (iPad unplugged, or auto-connect turned
                // off) while Sidecar was still connecting. Undo a connection that
                // went through anyway.
                if error == nil {
                    Sidecar.disconnect(from: device) { _ in }
                }
                return
            }
            if let error {
                // The retry timer makes the next attempt.
                lastError = error.localizedDescription
                NSLog("Sideclamp: connect failed: %@", String(describing: error))
                // Start the wait again from now. Sidecar's background process quits 1 second after a
                // connection fails, which clears anything stuck, but a new call within that second keeps it running.
                scheduleRetry()
                return
            }
            lastError = nil
            stopConnecting()
        }
        scheduleRetry()
    }

    private func scheduleRetry() {
        guard deadline != nil else { return }
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(
            timeInterval: retryInterval,
            target: self,
            selector: #selector(attemptConnection),
            userInfo: nil,
            repeats: false
        )
    }

    // Menu ----
    // Rebuild the menu each time its opened, so we don't have to track state in the background
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: statusText(), action: nil, keyEquivalent: "")
        menu.addItem(.separator())

        if !Sidecar.connectedDevices.isEmpty {
            addItem(to: menu, title: "Disconnect", action: #selector(disconnect))
        } else if usb.iPadAttached {
            addItem(to: menu, title: "Connect now", action: #selector(connectNow))
        } else {
            // Greyed out: there is no iPad on USB to connect to.
            menu.addItem(withTitle: "Connect now", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())

        addItem(to: menu, title: "Auto-connect when plugged in", action: #selector(toggleAutoConnect))
            .state = autoConnect ? .on : .off
        menu.addItem(withTitle: "Never connect to", action: nil, keyEquivalent: "").submenu = neverConnectMenu()
        addItem(to: menu, title: "Launch at login", action: #selector(toggleLaunchAtLogin))
            .state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())

        addItem(to: menu, title: "Quit Sideclamp", action: #selector(quit))
    }

    // Lists every iPad Sidecar can see, plus the ones already ticked so they can be unticked when out of range.
    private func neverConnectMenu() -> NSMenu {
        var names = neverConnect
        let devices = Sidecar.availableDevices + Sidecar.connectedDevices
        for (model, sameModel) in Dictionary(grouping: devices, by: Sidecar.model(of:)) {
            guard let model else { continue }
            names[model] = Set(sameModel.map(Sidecar.name(of:))).sorted().joined(separator: ", ")
        }

        let menu = NSMenu()
        if names.isEmpty {
            menu.addItem(withTitle: "No iPads found", action: nil, keyEquivalent: "")
        }
        for (model, name) in names.sorted(by: { $0.value < $1.value }) {
            let item = addItem(to: menu, title: name, action: #selector(toggleNeverConnect(_:)))
            item.representedObject = model
            item.state = neverConnect[model] != nil ? .on : .off
        }
        return menu
    }

    @discardableResult
    private func addItem(to menu: NSMenu, title: String, action: Selector) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func statusText() -> String {
        if !Sidecar.isAvailable {
            return "Sidecar framework not found on this macOS"
        }
        if let device = Sidecar.connectedDevices.first {
            return "Connected to \(Sidecar.name(of: device))"
        }
        if deadline != nil {
            return "Connecting…"
        }
        if let lastError {
            return "Failed: \(lastError)"
        }
        if usb.iPadAttached {
            return "iPad plugged in, not connected"
        }
        if usb.onlyIgnoredAttached {
            return "iPad plugged in, set to never connect"
        }
        return "iPad not plugged in"
    }

    @objc private func connectNow() {
        startConnecting()
    }

    @objc private func disconnect() {
        stopConnecting()
        guard let device = Sidecar.connectedDevices.first else { return }
        Sidecar.disconnect(from: device) { [self] error in
            if let error { lastError = error.localizedDescription }
        }
    }

    @objc private func toggleAutoConnect() {
        autoConnect.toggle()
        if autoConnect {
            connectIfPluggedIn()
        } else {
            stopConnecting()
        }
    }

    @objc private func toggleNeverConnect(_ item: NSMenuItem) {
        guard let model = item.representedObject as? String else { return }
        if neverConnect[model] != nil {
            neverConnect[model] = nil
            return
        }
        neverConnect[model] = item.title

        // Cancel a connect call to this iPad that Sidecar has not answered yet.
        if callStarted != nil, let callDevice, Sidecar.model(of: callDevice) == model {
            callStarted = nil
            Sidecar.disconnect(from: callDevice) { error in
                if let error { NSLog("Sideclamp: cancel failed: %@", String(describing: error)) }
            }
        }
        if !usb.iPadAttached {
            lastError = nil
            stopConnecting()
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            lastError = "launch at login: \(error.localizedDescription)"
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
