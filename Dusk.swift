import AppKit
import CoreLocation
import ServiceManagement

// MARK: - Dusk Menu Bar App
// Sets external monitor brightness over DDC/CI: one level by day, another after sunset.
// DDC writes go through m1ddc, bundled in Contents/Helpers. Writes only — many monitors never answer reads.

// MARK: - Sun

enum Sun {
    static func times(on day: Date, lat: Double, lon: Double) -> (rise: Date, set: Date)? {
        let rad = Double.pi / 180
        guard let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) else { return nil }
        let jdNoon = noon.timeIntervalSince1970 / 86400 + 2440587.5
        // Pick the cycle whose solar transit falls on this local day.
        let n = (jdNoon - 2451545.0 + lon / 360).rounded()
        let jStar = n - lon / 360
        let m = (357.5291 + 0.98560028 * jStar).truncatingRemainder(dividingBy: 360)
        let c = 1.9148 * sin(m * rad) + 0.02 * sin(2 * m * rad) + 0.0003 * sin(3 * m * rad)
        let lambda = (m + c + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = 2451545.0 + jStar + 0.0053 * sin(m * rad) - 0.0069 * sin(2 * lambda * rad)
        let sinDec = sin(lambda * rad) * sin(23.4397 * rad)
        let cosDec = cos(asin(sinDec))
        let cosW = (sin(-0.833 * rad) - sin(lat * rad) * sinDec) / (cos(lat * rad) * cosDec)
        guard abs(cosW) <= 1 else { return nil }
        let w = acos(cosW) / rad
        func date(_ j: Double) -> Date { Date(timeIntervalSince1970: (j - 2440587.5) * 86400) }
        return (date(transit - w / 360), date(transit + w / 360))
    }
}

// MARK: - Icon

enum DuskIcon {
    static func image(night: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            draw(night: night)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = night ? "Dusk (night)" : "Dusk (day)"
        return img
    }

    static func draw(night: Bool) {
        NSColor.black.set()
        let cx: CGFloat = 9, horizon: CGFloat = 7.5, r: CGFloat = 4.25
        func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x0, y: y0))
            p.line(to: NSPoint(x: x1, y: y1))
            p.lineWidth = 1.5
            p.lineCapStyle = .round
            p.stroke()
        }

        let sun = NSBezierPath()
        sun.appendArc(withCenter: NSPoint(x: cx, y: horizon), radius: r, startAngle: 0, endAngle: 180)
        if night {
            sun.close()
            sun.fill()
        } else {
            sun.lineWidth = 1.5
            sun.stroke()
            for deg in [45.0, 90.0, 135.0] {
                let a = CGFloat(deg * .pi / 180)
                line(cx + cos(a) * 6.25, horizon + sin(a) * 6.25, cx + cos(a) * 8.25, horizon + sin(a) * 8.25)
            }
        }

        line(1.75, horizon, 16.25, horizon)
        line(4.5, 4.5, 13.5, 4.5)
        line(7, 1.5, 11, 1.5)
    }
}

// MARK: - DDC (via m1ddc)

enum DDC {
    static let tool: String? = {
        let path = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/m1ddc").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }()

    private static let queue = DispatchQueue(label: "dusk.ddc")

    @discardableResult
    private static func run(_ args: [String]) -> String {
        guard let tool else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // The built-in panel shows up as "Unknown Display"; everything else is an external monitor.
    static func externalDisplays() -> [(name: String, uuid: String)] {
        let regex = try! NSRegularExpression(pattern: #"^\[\d+\] (.+) \(([0-9A-Fa-f-]{36})\)$"#)
        return run(["display", "list"]).split(separator: "\n").compactMap { line in
            let s = String(line)
            guard let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let nameR = Range(m.range(at: 1), in: s),
                  let uuidR = Range(m.range(at: 2), in: s) else { return nil }
            let name = String(s[nameR])
            return name == "Unknown Display" ? nil : (name, String(s[uuidR]))
        }
    }

    static func setBrightness(_ level: Int, completion: @escaping ([String]) -> Void) {
        queue.async {
            let displays = externalDisplays()
            for d in displays {
                run(["display", d.uuid, "set", "luminance", String(level)])
            }
            DispatchQueue.main.async { completion(displays.map(\.name)) }
        }
    }
}

// MARK: - App

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, CLLocationManagerDelegate {
    private enum Phase { case day, night }

    private var statusItem: NSStatusItem!
    private let location = CLLocationManager()
    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private var lastApplied: Int?
    private var manualLevel: Int?
    private var manualUntil: Date?
    private var displayNames: [String] = []
    private var sliderWork: DispatchWorkItem?

    private var statusLine: NSMenuItem!
    private var scheduleLine: NSMenuItem!
    private var warningLine: NSMenuItem!
    private var slider: NSSlider!
    private var sliderLabel: NSTextField!
    private var autoItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var dayItems: [NSMenuItem] = []
    private var nightItems: [NSMenuItem] = []

    private let dayLevels = [100, 80, 60, 40]
    private let nightLevels = [50, 30, 20, 10, 0]

    private var dayLevel: Int {
        get { defaults.object(forKey: "dayLevel") as? Int ?? 80 }
        set { defaults.set(newValue, forKey: "dayLevel") }
    }
    private var nightLevel: Int {
        get { defaults.object(forKey: "nightLevel") as? Int ?? 20 }
        set { defaults.set(newValue, forKey: "nightLevel") }
    }
    private var autoEnabled: Bool {
        get { defaults.object(forKey: "auto") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "auto") }
    }
    private var coords: (lat: Double, lon: Double)? {
        guard defaults.object(forKey: "lat") != nil else { return nil }
        return (defaults.double(forKey: "lat"), defaults.double(forKey: "lon"))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        buildMenu()

        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyReduced
        location.requestWhenInUseAuthorization()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(reapplySoon), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(reapplySoon), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reapplySoon),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
        tick(force: true)
    }

    // MARK: Schedule

    private func schedule(at now: Date = Date()) -> (phase: Phase, next: Date, rise: Date, set: Date, fromLocation: Bool) {
        let cal = Calendar.current
        func fallback(_ day: Date) -> (Date, Date) {
            (cal.date(bySettingHour: 7, minute: 0, second: 0, of: day)!,
             cal.date(bySettingHour: 19, minute: 0, second: 0, of: day)!)
        }
        func times(_ day: Date) -> (Date, Date, Bool) {
            if let c = coords, let t = Sun.times(on: day, lat: c.lat, lon: c.lon) { return (t.rise, t.set, true) }
            let f = fallback(day)
            return (f.0, f.1, false)
        }
        let (rise, set, real) = times(now)
        if now < rise { return (.night, rise, rise, set, real) }
        if now < set { return (.day, set, rise, set, real) }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now)!
        return (.night, times(tomorrow).0, rise, set, real)
    }

    private func desiredLevel() -> Int? {
        if let m = manualLevel, let until = manualUntil, Date() < until { return m }
        manualLevel = nil
        manualUntil = nil
        guard autoEnabled else { return nil }
        return schedule().phase == .day ? dayLevel : nightLevel
    }

    private func tick(force: Bool = false) {
        if let level = desiredLevel(), force || level != lastApplied {
            apply(level)
        }
        refreshMenu()
    }

    private func apply(_ level: Int) {
        lastApplied = level
        DDC.setBrightness(level) { [weak self] names in
            self?.displayNames = names
            self?.refreshMenu()
        }
    }

    // Monitors often reset or ignore DDC right after waking, so wait a moment and resend.
    @objc private func reapplySoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            if let level = self.desiredLevel() ?? self.lastApplied { self.apply(level) }
            self.refreshMenu()
        }
    }

    // MARK: Location

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined, .denied, .restricted: refreshMenu()
        default: manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        defaults.set(loc.coordinate.latitude, forKey: "lat")
        defaults.set(loc.coordinate.longitude, forKey: "lon")
        tick()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self

        statusLine = disabledItem("")
        menu.addItem(statusLine)
        scheduleLine = disabledItem("")
        menu.addItem(scheduleLine)
        warningLine = disabledItem("")
        warningLine.isHidden = true
        menu.addItem(warningLine)

        menu.addItem(.separator())
        menu.addItem(sliderItem())
        menu.addItem(.separator())

        let dayMenu = NSMenu()
        for level in dayLevels {
            let item = NSMenuItem(title: "\(level)%", action: #selector(pickDay(_:)), keyEquivalent: "")
            item.target = self
            item.tag = level
            dayItems.append(item)
            dayMenu.addItem(item)
        }
        let dayParent = NSMenuItem(title: "Day Brightness", action: nil, keyEquivalent: "")
        dayParent.submenu = dayMenu
        menu.addItem(dayParent)

        let nightMenu = NSMenu()
        for level in nightLevels {
            let item = NSMenuItem(title: "\(level)%", action: #selector(pickNight(_:)), keyEquivalent: "")
            item.target = self
            item.tag = level
            nightItems.append(item)
            nightMenu.addItem(item)
        }
        let nightParent = NSMenuItem(title: "Night Brightness", action: nil, keyEquivalent: "")
        nightParent.submenu = nightMenu
        menu.addItem(nightParent)

        autoItem = NSMenuItem(title: "Follow Sunset Schedule", action: #selector(toggleAuto), keyEquivalent: "")
        autoItem.target = self
        menu.addItem(autoItem)

        menu.addItem(.separator())

        loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)

        let quit = NSMenuItem(title: "Quit Dusk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func sliderItem() -> NSMenuItem {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        let icon = NSImageView(frame: NSRect(x: 14, y: 6, width: 18, height: 18))
        icon.image = DuskIcon.image(night: false)
        icon.contentTintColor = .secondaryLabelColor
        slider = NSSlider(value: 50, minValue: 0, maxValue: 100, target: self, action: #selector(sliderMoved))
        slider.frame = NSRect(x: 38, y: 4, width: 150, height: 22)
        slider.isContinuous = true
        sliderLabel = NSTextField(labelWithString: "50%")
        sliderLabel.frame = NSRect(x: 192, y: 7, width: 42, height: 16)
        sliderLabel.alignment = .right
        sliderLabel.textColor = .secondaryLabelColor
        sliderLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        view.addSubview(icon)
        view.addSubview(slider)
        view.addSubview(sliderLabel)
        let item = NSMenuItem()
        item.view = view
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
    }

    private func refreshMenu() {
        let s = schedule()
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        fmt.dateStyle = .none

        let level = desiredLevel() ?? lastApplied
        // Leave the knob alone mid-drag: DDC writes finish while the user is still dragging,
        // and resetting it to the last value sent would snap it back under their finger.
        if let level, NSEvent.pressedMouseButtons == 0 { slider.integerValue = level }
        sliderLabel.stringValue = "\(slider.integerValue)%"

        if manualLevel != nil, let until = manualUntil {
            let untilText = until == .distantFuture ? "" : " until \(fmt.string(from: until))"
            statusLine.title = "Manual · \(manualLevel!)%\(untilText)"
        } else if autoEnabled {
            statusLine.title = "\(s.phase == .day ? "Day" : "Night") · \(level ?? 0)% · next change \(fmt.string(from: s.next))"
        } else {
            statusLine.title = "Schedule off"
        }

        let source = s.fromLocation ? "" : " (no location, using defaults)"
        scheduleLine.title = "Sunrise \(fmt.string(from: s.rise)) · Sunset \(fmt.string(from: s.set))\(source)"

        if DDC.tool == nil {
            warningLine.title = "m1ddc helper missing: reinstall Dusk"
            warningLine.isHidden = false
        } else if lastApplied != nil && displayNames.isEmpty {
            warningLine.title = "No external display found"
            warningLine.isHidden = false
        } else {
            warningLine.isHidden = true
        }

        for item in dayItems { item.state = item.tag == dayLevel ? .on : .off }
        for item in nightItems { item.state = item.tag == nightLevel ? .on : .off }
        autoItem.state = autoEnabled ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off

        statusItem.button?.image = DuskIcon.image(night: s.phase == .night)
    }

    // MARK: Actions

    @objc private func sliderMoved() {
        let level = slider.integerValue
        sliderLabel.stringValue = "\(level)%"
        manualLevel = level
        manualUntil = autoEnabled ? schedule().next : .distantFuture
        // Debounce so dragging doesn't flood the monitor with DDC writes.
        sliderWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.apply(level)
            self?.refreshMenu()
        }
        sliderWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    @objc private func pickDay(_ sender: NSMenuItem) {
        dayLevel = sender.tag
        if schedule().phase == .day { clearManual() }
        tick()
    }

    @objc private func pickNight(_ sender: NSMenuItem) {
        nightLevel = sender.tag
        if schedule().phase == .night { clearManual() }
        tick()
    }

    @objc private func toggleAuto() {
        autoEnabled.toggle()
        clearManual()
        tick(force: true)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
        refreshMenu()
    }

    private func clearManual() {
        manualLevel = nil
        manualUntil = nil
    }
}

// MARK: - Entry Point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
