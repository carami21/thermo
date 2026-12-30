//  AppDelegate.swift — status item, sampling timer, settings menu, preferences.
//
//  Left click on the menu bar item opens the glass panel; right click (or
//  control-click) opens settings. There is deliberately no Dock icon and no
//  window: this is an agent app and the menu bar is the whole interface.

import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let monitor = Monitor()
    private let glass = GlassPanelController()
    private let widget = DesktopWidgetController()
    private let settingsMenu = NSMenu()
    private var timer: Timer?

    private enum Key {
        static let unit = "unit"
        static let interval = "interval"
        static let style = "style"
        static let tintWhenHot = "tintWhenHot"
        static let hasLaunchedBefore = "hasLaunchedBefore"
        static let widgetEnabled = "widgetEnabled"
        static let widgetSize = "widgetSize"
        static let widgetLocked = "widgetLocked"
        static let widgetClickable = "widgetClickable"
        static let widgetOriginX = "widgetOriginX"
        static let widgetOriginY = "widgetOriginY"
        static let widgetDisplay = "widgetDisplay"
        static let widgetRelX = "widgetRelX"
        static let widgetRelY = "widgetRelY"
        static let widgetOpacity = "widgetOpacity"
    }

    private enum BarStyle: Int { case iconAndTemp = 0, tempOnly = 1, iconOnly = 2 }

    private var unit: TempUnit {
        get { TempUnit(rawValue: UserDefaults.standard.string(forKey: Key.unit) ?? "") ?? .celsius }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Key.unit); refreshNow() }
    }
    private var interval: Double {
        get {
            let v = UserDefaults.standard.double(forKey: Key.interval)
            return v > 0 ? v : 2
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.interval); restartTimer() }
    }
    private var style: BarStyle {
        get { BarStyle(rawValue: UserDefaults.standard.integer(forKey: Key.style)) ?? .iconAndTemp }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Key.style); refreshNow() }
    }
    private var tintWhenHot: Bool {
        get {
            if UserDefaults.standard.object(forKey: Key.tintWhenHot) == nil { return true }
            return UserDefaults.standard.bool(forKey: Key.tintWhenHot)
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.tintWhenHot); refreshNow() }
    }

    private var widgetEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Key.widgetEnabled) }
        set { UserDefaults.standard.set(newValue, forKey: Key.widgetEnabled); applyWidget() }
    }
    private var widgetSize: DesktopWidgetController.Size {
        // integer(forKey:) returns 0 for an unset key, which is .small —
        // check for the key itself so the default is genuinely medium.
        get {
            guard UserDefaults.standard.object(forKey: Key.widgetSize) != nil else { return .medium }
            return .init(rawValue: UserDefaults.standard.integer(forKey: Key.widgetSize)) ?? .medium
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Key.widgetSize); applyWidget() }
    }
    // Unlocked by default. Locked-by-default made the tile read as fixed
    // furniture: there is no way to discover a drag that does nothing, and
    // the lock is only worth having once you have placed it where you want.
    private var widgetLocked: Bool {
        get { UserDefaults.standard.bool(forKey: Key.widgetLocked) }
        set { UserDefaults.standard.set(newValue, forKey: Key.widgetLocked); applyWidget() }
    }

    private var widgetOpacity: Double {
        get {
            let v = UserDefaults.standard.double(forKey: Key.widgetOpacity)
            return v > 0 ? v : 1.0
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.widgetOpacity); applyWidget() }
    }

    private var widgetClickable: Bool {
        get {
            if UserDefaults.standard.object(forKey: Key.widgetClickable) == nil { return true }
            return UserDefaults.standard.bool(forKey: Key.widgetClickable)
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.widgetClickable); applyWidget() }
    }

    private var savedPlacement: WidgetPlacement? {
        let d = UserDefaults.standard
        guard d.object(forKey: Key.widgetOriginX) != nil else { return nil }
        return WidgetPlacement(
            displayID: d.integer(forKey: Key.widgetDisplay),
            // Written since the multi-display rewrite; absent for a position
            // saved by an older build, where the absolute origin is all there is.
            relX: d.object(forKey: Key.widgetRelX) as? Double ?? 0,
            relY: d.object(forKey: Key.widgetRelY) as? Double ?? 0,
            originX: d.double(forKey: Key.widgetOriginX),
            originY: d.double(forKey: Key.widgetOriginY))
    }

    private func saveWidgetOrigin() {
        guard widgetEnabled, let p = widget.placement else { return }
        let d = UserDefaults.standard
        d.set(p.originX, forKey: Key.widgetOriginX)
        d.set(p.originY, forKey: Key.widgetOriginY)
        d.set(p.displayID, forKey: Key.widgetDisplay)
        d.set(p.relX, forKey: Key.widgetRelX)
        d.set(p.relY, forKey: Key.widgetRelY)
    }

    /// Re-applies every widget preference and shows or hides it.
    private func applyWidget() {
        widget.applySize(widgetSize)
        widget.setLocked(widgetLocked)
        widget.setClickable(widgetClickable)
        widget.setOpacity(widgetOpacity)
        if widgetEnabled {
            widget.restore(savedPlacement)
            widget.show()
        } else {
            widget.hide()
        }
        rebuildOptionStates()
    }

    private var note: String? {
        if !monitor.sensorsAvailable { return "No temperature sensors readable on this Mac." }
        if !monitor.fansAvailable { return "Fan speeds unavailable (no SMC access)." }
        return nil
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        glass.onSettings = { [weak self] button in
            guard let self else { return }
            self.rebuildOptionStates()
            self.settingsMenu.popUp(positioning: nil,
                                    at: NSPoint(x: 0, y: button.bounds.height + 6),
                                    in: button)
        }

        widget.onClick = { [weak self] in
            guard let self else { return }
            self.refreshNow()
            self.glass.toggle(anchor: self.widget.frame)
        }
        widget.onMoved = { [weak self] in self?.saveWidgetOrigin() }

        buildSettingsMenu()
        applyWidget()
        refreshNow()
        restartTimer()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        NotificationCenter.default.addObserver(
            self, selector: #selector(thermalStateChanged),
            name: ProcessInfo.thermalStateDidChangeNotification, object: nil)

        // The menu bar is crowded on most Macs and a notch can swallow a new
        // item outright, so reveal the panel once so it can actually be found.
        if !UserDefaults.standard.bool(forKey: Key.hasLaunchedBefore) {
            UserDefaults.standard.set(true, forKey: Key.hasLaunchedBefore)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, let button = self.statusItem.button else { return }
                self.glass.show(relativeTo: button)
            }
        }

        if ProcessInfo.processInfo.environment["THERMO_SELFTEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.runSelfTest()
            }
        }
        if let mode = ProcessInfo.processInfo.environment["THERMO_LOGIN"] {
            DispatchQueue.main.async { [weak self] in self?.runLoginCommand(mode) }
        }

        // THERMO_WIDGET=topleft|topright|bottomleft|bottomright|centre|off
        // parks the desktop widget and persists it, then exits.
        if let corner = ProcessInfo.processInfo.environment["THERMO_WIDGET"] {
            DispatchQueue.main.async { [weak self] in self?.runWidgetCommand(corner) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        saveWidgetOrigin()
    }

    @objc private func thermalStateChanged() {
        DispatchQueue.main.async { [weak self] in self?.refreshNow() }
    }

    private func restartTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, target: self,
                      selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
        rebuildOptionStates()
    }

    @objc private func tick() { refreshNow() }

    // MARK: Click handling

    @objc private func statusItemClicked() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        let isSecondary = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true

        if isSecondary {
            glass.hide()
            rebuildOptionStates()
            // Temporarily attaching the menu is the supported way to pop it
            // from a status item that otherwise uses a click action.
            statusItem.menu = settingsMenu
            button.performClick(nil)
            statusItem.menu = nil
        } else {
            refreshNow()
            glass.toggle(relativeTo: button)
        }
    }

    // MARK: Sampling

    private func refreshNow() {
        let reading = monitor.sample()
        glass.update(reading: reading, history: monitor.history, unit: unit, note: note)
        if widgetEnabled { widget.update(reading: reading, unit: unit) }
        updateStatusItem(reading)
        rebuildOptionStates()
    }

    private func updateStatusItem(_ reading: Reading) {
        guard let button = statusItem.button else { return }
        let showIcon = style != .tempOnly
        let showTemp = style != .iconOnly

        button.image = showIcon
            ? {
                let image = NSImage(systemSymbolName: symbolName(for: reading.coreAverage),
                                    accessibilityDescription: "Temperature")
                image?.isTemplate = true
                return image
            }()
            : nil

        guard showTemp else {
            button.attributedTitle = NSAttributedString(string: "")
            button.toolTip = tooltip(reading)
            return
        }

        let text = reading.coreAverage
            .map { String(format: "%.0f°", unit.convert($0).rounded()) } ?? "--°"

        var color = NSColor.labelColor
        if tintWhenHot, let headline = reading.coreAverage, headline >= 82 {
            color = Theme.heat(celsius: headline)
        }

        button.attributedTitle = NSAttributedString(
            string: showIcon ? " " + text : text,
            attributes: [.font: Theme.mono(12, .medium), .foregroundColor: color])
        button.toolTip = tooltip(reading)
    }

    private func symbolName(for celsius: Double?) -> String {
        guard let c = celsius else { return "thermometer.medium.slash" }
        switch c {
        case ..<60: return "thermometer.low"
        case ..<85: return "thermometer.medium"
        default:    return "thermometer.high"
        }
    }

    private func tooltip(_ r: Reading) -> String {
        var parts: [String] = []
        if let a = r.coreAverage {
            parts.append(String(format: "SoC avg %.1f%@", unit.convert(a), unit.suffix))
        }
        if let p = r.corePeak {
            parts.append(String(format: "peak %.1f%@", unit.convert(p), unit.suffix))
        }
        if !r.fans.isEmpty {
            parts.append(r.fans.map { $0.rpm < 1 ? "fan \($0.index + 1) off"
                                                 : "fan \($0.index + 1) \(Int($0.rpm)) rpm" }
                .joined(separator: ", "))
        }
        parts.append(r.pressure.label)
        return parts.joined(separator: " · ")
    }

    // MARK: Settings menu

    private var unitItems: [NSMenuItem] = []
    private var intervalItems: [NSMenuItem] = []
    private var styleItems: [NSMenuItem] = []
    private var tintItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var widgetShowItem: NSMenuItem!
    private var widgetLockItem: NSMenuItem!
    private var widgetClickItem: NSMenuItem!
    private var widgetSizeItems: [NSMenuItem] = []
    private var widgetOpacityItems: [NSMenuItem] = []
    private var widgetDragHintItem: NSMenuItem!

    private func buildSettingsMenu() {
        let unitMenu = NSMenu()
        for (title, value) in [("Celsius", TempUnit.celsius), ("Fahrenheit", TempUnit.fahrenheit)] {
            let item = NSMenuItem(title: title, action: #selector(selectUnit(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value.rawValue
            unitMenu.addItem(item)
            unitItems.append(item)
        }
        addSubmenu("Units", unitMenu)

        let intervalMenu = NSMenu()
        for seconds in [1.0, 2.0, 5.0, 10.0] {
            let title = seconds == 1 ? "Every second" : "Every \(Int(seconds)) seconds"
            let item = NSMenuItem(title: title, action: #selector(selectInterval(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            intervalMenu.addItem(item)
            intervalItems.append(item)
        }
        addSubmenu("Refresh", intervalMenu)

        let styleMenu = NSMenu()
        for (title, value) in [("Icon and temperature", BarStyle.iconAndTemp),
                               ("Temperature only", BarStyle.tempOnly),
                               ("Icon only", BarStyle.iconOnly)] {
            let item = NSMenuItem(title: title, action: #selector(selectStyle(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = value.rawValue
            styleMenu.addItem(item)
            styleItems.append(item)
        }
        tintItem = NSMenuItem(title: "Tint when hot", action: #selector(toggleTint),
                              keyEquivalent: "")
        tintItem.target = self
        styleMenu.addItem(.separator())
        styleMenu.addItem(tintItem)
        addSubmenu("Menu bar", styleMenu)

        let widgetMenu = NSMenu()
        widgetShowItem = NSMenuItem(title: "Show on desktop", action: #selector(toggleWidget),
                                    keyEquivalent: "")
        widgetShowItem.target = self
        widgetMenu.addItem(widgetShowItem)
        widgetMenu.addItem(.separator())

        for size in DesktopWidgetController.Size.allCases {
            let item = NSMenuItem(title: size.title, action: #selector(selectWidgetSize(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = size.rawValue
            widgetMenu.addItem(item)
            widgetSizeItems.append(item)
        }
        widgetMenu.addItem(.separator())

        let positionMenu = NSMenu()
        for corner in DesktopWidgetController.Corner.allCases {
            let item = NSMenuItem(title: corner.title, action: #selector(moveWidget(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = corner.rawValue
            positionMenu.addItem(item)
        }
        let positionRoot = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
        positionRoot.submenu = positionMenu
        widgetMenu.addItem(positionRoot)

        let opacityMenu = NSMenu()
        for value in [1.0, 0.8, 0.6, 0.4] {
            let item = NSMenuItem(title: "\(Int(value * 100))%",
                                  action: #selector(selectWidgetOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            opacityMenu.addItem(item)
            widgetOpacityItems.append(item)
        }
        let opacityRoot = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        opacityRoot.submenu = opacityMenu
        widgetMenu.addItem(opacityRoot)

        widgetLockItem = NSMenuItem(title: "Lock in place",
                                    action: #selector(toggleWidgetLock), keyEquivalent: "")
        widgetLockItem.target = self
        widgetMenu.addItem(widgetLockItem)

        // The tile is draggable by default, which nothing on screen announces
        // until you hover it. This line is the standing explanation.
        widgetDragHintItem = NSMenuItem(title: "Drag the tile to move it",
                                        action: nil, keyEquivalent: "")
        widgetDragHintItem.isEnabled = false
        widgetMenu.addItem(widgetDragHintItem)

        widgetClickItem = NSMenuItem(title: "Click opens diagnostics",
                                     action: #selector(toggleWidgetClickable), keyEquivalent: "")
        widgetClickItem.target = self
        widgetMenu.addItem(widgetClickItem)
        addSubmenu("Desktop widget", widgetMenu)

        settingsMenu.addItem(.separator())

        loginItem = NSMenuItem(title: "Open at login", action: #selector(toggleLogin),
                               keyEquivalent: "")
        loginItem.target = self
        settingsMenu.addItem(loginItem)

        let copyItem = NSMenuItem(title: "Copy sensor report", action: #selector(copyReport),
                                  keyEquivalent: "c")
        copyItem.target = self
        settingsMenu.addItem(copyItem)

        settingsMenu.addItem(.separator())
        settingsMenu.addItem(NSMenuItem(title: "Quit Thermo",
                                        action: #selector(NSApplication.terminate(_:)),
                                        keyEquivalent: "q"))
    }

    private func addSubmenu(_ title: String, _ submenu: NSMenu) {
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.submenu = submenu
        settingsMenu.addItem(root)
    }

    private func rebuildOptionStates() {
        let u = unit.rawValue
        for item in unitItems { item.state = (item.representedObject as? String) == u ? .on : .off }
        for item in intervalItems {
            item.state = (item.representedObject as? Double) == interval ? .on : .off
        }
        for item in styleItems {
            item.state = (item.representedObject as? Int) == style.rawValue ? .on : .off
        }
        tintItem?.state = tintWhenHot ? .on : .off
        loginItem?.state = isLoginEnabled ? .on : .off
        widgetShowItem?.state = widgetEnabled ? .on : .off
        widgetLockItem?.state = widgetLocked ? .on : .off
        widgetClickItem?.state = widgetClickable ? .on : .off
        for item in widgetSizeItems {
            item.state = (item.representedObject as? Int) == widgetSize.rawValue ? .on : .off
        }
        for item in widgetOpacityItems {
            item.state = (item.representedObject as? Double) == widgetOpacity ? .on : .off
        }
        widgetDragHintItem?.title = widgetLocked
            ? "Unlock to drag the tile"
            : "Drag the tile to move it \u{2014} \u{2325} for no snapping"
        widgetDragHintItem?.isHidden = !widgetEnabled
    }

    // MARK: Actions

    @objc private func selectUnit(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let value = TempUnit(rawValue: raw) else { return }
        unit = value
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Double else { return }
        interval = seconds
    }

    @objc private func selectStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? Int,
              let value = BarStyle(rawValue: raw) else { return }
        style = value
    }

    @objc private func toggleTint() { tintWhenHot.toggle() }

    @objc private func toggleWidget() {
        if widgetEnabled { saveWidgetOrigin() }
        widgetEnabled.toggle()
        if widgetEnabled { refreshNow() }
    }

    @objc private func toggleWidgetLock() {
        // Locking freezes wherever it is now, so bank that position first.
        if !widgetLocked { saveWidgetOrigin() }
        widgetLocked.toggle()
    }

    @objc private func selectWidgetOpacity(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        widgetOpacity = value
    }

    /// A display change can strand the tile off-screen; pull it back and
    /// re-save, so the recovery survives the next launch too.
    @objc private func screensChanged() {
        guard widgetEnabled else { return }
        widget.reclampIntoScreens()
        saveWidgetOrigin()
    }

    @objc private func toggleWidgetClickable() { widgetClickable.toggle() }

    @objc private func selectWidgetSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? Int,
              let size = DesktopWidgetController.Size(rawValue: raw) else { return }
        widgetSize = size
        refreshNow()
    }

    @objc private func moveWidget(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? Int,
              let corner = DesktopWidgetController.Corner(rawValue: raw) else { return }
        if !widgetEnabled { widgetEnabled = true }
        widget.move(to: corner)
        saveWidgetOrigin()
        refreshNow()
    }

    @objc private func copyReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(monitor.rawReport(), forType: .string)
    }

    // MARK: Login item

    private var isLoginEnabled: Bool { SMAppService.mainApp.status == .enabled }

    @objc private func toggleLogin() {
        do {
            if isLoginEnabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change the login item"
            alert.informativeText = """
                \(error.localizedDescription)

                macOS often refuses this for an app that is not in /Applications. \
                Move Thermo.app to /Applications and try again, or add it manually \
                in System Settings › General › Login Items.
                """
            alert.alertStyle = .warning
            alert.runModal()
        }
        rebuildOptionStates()
    }

    // MARK: Headless commands

    private func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled:          return "enabled"
        case .notRegistered:    return "notRegistered"
        case .notFound:         return "notFound"
        case .requiresApproval: return "requiresApproval"
        @unknown default:       return "unknown"
        }
    }

    private func runLoginCommand(_ mode: String) {
        let service = SMAppService.mainApp
        print("bundle    : \(Bundle.main.bundlePath)")
        print("before    : \(describe(service.status))")
        do {
            switch mode {
            case "on":  if service.status != .enabled { try service.register() }
            case "off": try service.unregister()
            default:    break
            }
        } catch {
            print("error     : \(error.localizedDescription)")
            print("after     : \(describe(service.status))")
            exit(2)
        }
        print("after     : \(describe(service.status))")
        exit(service.status == .enabled || mode == "off" ? 0 : 3)
    }

    private func runWidgetCommand(_ raw: String) {
        let corners: [String: DesktopWidgetController.Corner] = [
            "topleft": .topLeft, "topright": .topRight,
            "bottomleft": .bottomLeft, "bottomright": .bottomRight,
            "centre": .centre, "center": .centre,
        ]
        let key = raw.lowercased().replacingOccurrences(of: "-", with: "")
                                  .replacingOccurrences(of: " ", with: "")
        if key == "off" {
            widgetEnabled = false
            print("widget: hidden")
            exit(0)
        }
        guard let corner = corners[key] else {
            print("unknown position '\(raw)' — use topleft, topright, bottomleft, "
                + "bottomright, centre or off")
            exit(2)
        }
        if !widgetEnabled { widgetEnabled = true }
        widget.applySize(widgetSize)
        widget.move(to: corner)
        saveWidgetOrigin()
        UserDefaults.standard.synchronize()
        let f = widget.frame
        print("widget: \(corner.title) at \(Int(f.origin.x)),\(Int(f.origin.y)) "
            + "(\(Int(f.width))x\(Int(f.height)))")
        exit(0)
    }

    private func runSelfTest() {
        refreshNow()
        guard let button = statusItem.button else { print("FAIL: no button"); exit(1) }
        print("status item present   : yes")
        print("menu bar title        : '\(button.attributedTitle.string)'")
        print("menu bar icon         : \(button.image == nil ? "none" : "symbol image set")")
        print("tooltip               : \(button.toolTip ?? "-")")
        print("panel size            : \(Int(PanelView.width)) x \(Int(glass.content.fittingHeight)) pt")
        print("settings menu items   : \(settingsMenu.numberOfItems)")
        print("sensors available     : \(monitor.sensorsAvailable)")
        print("fans available        : \(monitor.fansAvailable)")
        print("status note           : \(note ?? "none")")

        // Prove the desktop widget sits below application windows.
        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let normalLevel = Int(CGWindowLevelForKey(.normalWindow))
        widgetEnabled = true
        refreshNow()
        let apps = monitor.sample().topApps
        print("heat sources found    : \(apps.count)")
        for a in apps {
            print(String(format: "   %-24@ %5.1f%% of a core", a.name as NSString, a.cores * 100))
        }
        print("widget clickable      : \(widgetClickable)")
        print("widget visible        : \(widget.isVisible ? "yes" : "NO")")
        print("widget frame          : \(Int(widget.frame.origin.x)),\(Int(widget.frame.origin.y)) "
            + "\(Int(widget.frame.width))x\(Int(widget.frame.height))")
        print("widget level          : \(widget.windowLevel) "
            + "(desktop \(desktopLevel), normal window \(normalLevel))")
        print("below app windows     : \(widget.windowLevel < normalLevel ? "yes" : "NO")")
        print("widget draggable      : \(!widgetLocked)")
        print("widget opacity        : \(widgetOpacity)")

        // Free placement is only safe if it cannot put the tile somewhere you
        // can no longer reach, so prove the clamp, the snap and the recovery.
        let tile = widget.frame.size
        let runaway = NSPoint(x: -5000, y: -5000)
        let rescued = widget.settle(runaway, size: tile, freeform: false)
        let landed = NSScreen.screens.contains {
            $0.visibleFrame.contains(NSRect(origin: rescued, size: tile))
        }
        print("drag clamped to screen: \(landed ? "yes" : "NO") "
            + "-> \(Int(rescued.x)),\(Int(rescued.y))")

        let area = widget.dragArea(for: widget.frame.origin, size: tile)
        let corner = NSPoint(x: area.maxX - tile.width - 24, y: area.maxY - tile.height - 24)
        let nearMiss = NSPoint(x: corner.x + 6, y: corner.y - 5)
        let snapped = widget.settle(nearMiss, size: tile, freeform: false)
        let freehand = widget.settle(nearMiss, size: tile, freeform: true)
        func same(_ a: NSPoint, _ b: NSPoint) -> Bool {
            abs(a.x - b.x) < 0.5 && abs(a.y - b.y) < 0.5
        }
        print("snaps to corner       : \(same(snapped, corner) ? "yes" : "NO")")
        print("option drag unsnapped : \(same(freehand, nearMiss) ? "yes" : "NO")")

        // A position saved on a display that has since been unplugged.
        widget.restore(WidgetPlacement(displayID: 999_999, relX: 0.5, relY: 0.5,
                                       originX: -9000, originY: -9000))
        let recovered = NSScreen.screens.contains { $0.visibleFrame.contains(widget.frame) }
        print("stale display recovered: \(recovered ? "yes" : "NO") "
            + "-> \(Int(widget.frame.origin.x)),\(Int(widget.frame.origin.y))")

        if let dir = ProcessInfo.processInfo.environment["THERMO_SHOTS"] {
            let idle = widget.renderPNG(hovered: false, to: dir + "/widget-idle.png")
            let hover = widget.renderPNG(hovered: true, to: dir + "/widget-hover.png")
            print("rendered tile states  : idle \(idle ? "ok" : "FAILED"), "
                + "hover \(hover ? "ok" : "FAILED")")
        }

        // Prove the popover actually presents.
        glass.show(relativeTo: button)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            print("panel visible         : \(self?.glass.isVisible == true ? "yes" : "NO")")
            exit(self?.glass.isVisible == true ? 0 : 1)
        }
    }
}
