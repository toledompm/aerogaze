import AppKit

final class Daemon: NSObject, NSMenuDelegate {
    enum Mode { case watch, run }

    private let options: Options
    private let mode: Mode
    private var settings: Settings
    private var calibration: Calibration?
    private var calibrationLoaded = Date.distantPast
    private var lastReloadCheck = Date.distantPast
    private var tracker: HeadTracker?
    private var smoothed: HeadPose?
    private var current: String?
    private var candidate: String?
    private var candidateSince = Date()
    private var faceVisible = true
    private var lastSave = Date()
    private var adapted = false
    private let learningRate = 0.05
    private let pointerEvents: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel]
    private var indicator: Indicator?
    private var session: CalibrationSession?
    private var statusItem: NSStatusItem?
    private var statusText = "Starting"
    private var signalSources: [DispatchSourceSignal] = []
    private var lock: Int32 = -1

    init(options: Options, mode: Mode) {
        self.options = options
        self.mode = mode
        self.settings = mode == .run ? Settings.load(options: options) : Settings.watch(options: options)
        super.init()
    }

    func start() -> Never {
        if mode == .run { acquireLock() }
        loadCalibration()
        guard HeadTracker.requestAccess() else { fail(cameraDenied) }

        do {
            tracker = try HeadTracker(fps: options.fps, camera: options.camera) { [weak self] pose in
                DispatchQueue.main.async { self?.handle(pose) }
            }
        } catch {
            fail("\(error)")
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        listenForSignals()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if mode == .run { buildStatusItem() }

        log("\(mode == .run ? "running" : "watching") with \(tracker?.deviceName ?? "camera")\(calibration == nil ? ", no calibration yet" : "")")
        apply()
        if mode == .run, calibration == nil { startCalibration() }

        app.run()
        exit(0)
    }

    private func acquireLock() {
        let url = Calibration.url.deletingLastPathComponent().appendingPathComponent("run.lock")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { fail("another aerogaze run is already running") }
        lock = fd
    }

    private func loadCalibration() {
        calibration = try? Calibration.load()
        calibrationLoaded = Date()
    }

    private func reloadIfChanged() {
        guard Date().timeIntervalSince(lastReloadCheck) >= 2 else { return }
        lastReloadCheck = Date()
        guard let modified = try? FileManager.default.attributesOfItem(atPath: Calibration.url.path)[.modificationDate] as? Date,
              modified > calibrationLoaded.addingTimeInterval(1) else { return }
        loadCalibration()
        adapted = false
        resetGaze()
        log("calibration reloaded from disk")
    }

    private func listenForSignals() {
        for (number, handler) in [(SIGUSR1, #selector(toggleEnabled)), (SIGINT, #selector(quit)), (SIGTERM, #selector(quit))] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in _ = self?.perform(handler) }
            source.resume()
            signalSources.append(source)
        }
    }

    private func apply() {
        if settings.enabled || session != nil {
            tracker?.start()
        } else {
            tracker?.stop()
            resetGaze()
            statusText = "Paused"
        }

        if settings.enabled, settings.overlay != .off, session == nil {
            let showLabel = settings.overlay == .full
            if indicator?.showLabel != showLabel {
                indicator?.close()
                indicator = Indicator(showLabel: showLabel)
            }
        } else {
            indicator?.close()
            indicator = nil
        }

        statusItem?.button?.image = NSImage(
            systemSymbolName: settings.enabled ? "eye" : "eye.slash",
            accessibilityDescription: "Aerogaze"
        )
    }

    private func resetGaze() {
        current = nil
        candidate = nil
        smoothed = nil
    }

    private func handle(_ pose: HeadPose?) {
        if let session {
            session.feed(pose)
            return
        }
        guard settings.enabled else { return }

        guard let pose else {
            if faceVisible { log("no face in view") }
            faceVisible = false
            candidate = nil
            statusText = "No face in view"
            indicator?.showNoFace()
            return
        }
        if !faceVisible { log("face back in view") }
        faceVisible = true

        if mode == .run { reloadIfChanged() }

        let previous = smoothed ?? pose
        var eyes = pose.eyes
        if let now = pose.eyes, let before = previous.eyes { eyes = before.blended(with: now, weight: 0.5) }
        let head = HeadPose(yaw: previous.yaw * 0.5 + pose.yaw * 0.5, pitch: previous.pitch * 0.5 + pose.pitch * 0.5, eyes: eyes)
        smoothed = head

        let learning = settings.learn ? adapt(to: head) : nil
        guard let calibration else {
            if mode == .watch { print(String(format: "yaw %6.1f  pitch %6.1f  | %@", head.yaw, head.pitch, head.eyes?.summary ?? "no eyes")) }
            return
        }

        let ranked = calibration.ranked(head)
        var target = ranked[0].monitor.name
        if let current, current != target,
           let currentDistance = ranked.first(where: { $0.monitor.name == current })?.distance,
           ranked[0].distance + options.margin > currentDistance {
            target = current
        }

        if mode == .watch {
            let distances = ranked.map { String(format: "%@ %.1f", $0.monitor.name, $0.distance) }.joined(separator: "  ")
            print(String(format: "yaw %6.1f  pitch %6.1f  | %@  | %@  -> %@", head.yaw, head.pitch, head.eyes?.summary ?? "no eyes", distances, target))
        }

        if target != candidate {
            candidate = target
            candidateSince = Date()
        }
        indicator?.show(head: head, ranked: ranked, candidate: candidate, current: current, learning: learning)
        guard target != current, Date().timeIntervalSince(candidateSince) >= settings.dwell else { return }

        if mode == .run, settings.switchFocus {
            let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            guard sinceKey >= options.typingHoldoff else { return }
            AeroSpace.focusMonitor(target)
        }
        current = target
        statusText = "Looking at \(target)"
        indicator?.show(head: head, ranked: ranked, candidate: candidate, current: current, learning: learning)
        log("looking at \(target)")
    }

    private func adapt(to head: HeadPose) -> String? {
        guard var calibration else { return nil }
        let sincePointer = pointerEvents
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .min() ?? .infinity
        guard sincePointer < 0.5 else { return nil }

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
              let index = calibration.monitors.firstIndex(where: { $0.name == screen.localizedName }) else { return nil }

        calibration.monitors[index].yaw += (head.yaw - calibration.monitors[index].yaw) * learningRate
        calibration.monitors[index].pitch += (head.pitch - calibration.monitors[index].pitch) * learningRate
        self.calibration = calibration
        adapted = true

        if Date().timeIntervalSince(lastSave) >= 30 { save() }
        return screen.localizedName
    }

    private func save() {
        guard adapted, let calibration else { return }
        do {
            try calibration.save()
            calibrationLoaded = Date()
            lastSave = Date()
            adapted = false
            let summary = calibration.monitors.map { String(format: "%@ %.1f/%.1f", $0.name, $0.yaw, $0.pitch) }.joined(separator: "  ")
            log("calibration adapted: \(summary)")
        } catch {
            log("cannot save calibration: \(error)")
        }
    }

    private func startCalibration() {
        guard session == nil else { return }
        session = CalibrationSession(options: options, camera: tracker?.deviceName ?? "") { [weak self] result in
            guard let self else { return }
            self.session = nil
            switch result {
            case .success(let calibration):
                self.calibration = calibration
                self.calibrationLoaded = Date()
                self.adapted = false
            case .failure(let error):
                log("calibration failed: \(error)")
            }
            self.resetGaze()
            self.apply()
        }
        statusText = "Calibrating"
        apply()
        session?.start()
    }

    @objc private func screensChanged() {
        guard let old = indicator else { return }
        old.close()
        indicator = Indicator(showLabel: old.showLabel)
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        menu.addItem(menuItem("Track gaze", #selector(toggleEnabled), on: settings.enabled))
        menu.addItem(menuItem("Switch AeroSpace focus", #selector(toggleFocus), on: settings.switchFocus))
        menu.addItem(menuItem("Learn from mouse", #selector(toggleLearn), on: settings.learn))

        let overlayMenu = NSMenu()
        for mode in OverlayMode.allCases {
            let choice = menuItem(mode.title, #selector(setOverlay(_:)), on: settings.overlay == mode)
            choice.representedObject = mode.rawValue
            overlayMenu.addItem(choice)
        }
        let overlay = NSMenuItem(title: "Overlay", action: nil, keyEquivalent: "")
        overlay.submenu = overlayMenu
        menu.addItem(overlay)

        let dwellMenu = NSMenu()
        for value in Settings.dwellChoices {
            let choice = menuItem(String(format: "%g s", value), #selector(setDwell(_:)), on: abs(settings.dwell - value) < 0.001)
            choice.representedObject = value
            dwellMenu.addItem(choice)
        }
        let dwell = NSMenuItem(title: "Dwell", action: nil, keyEquivalent: "")
        dwell.submenu = dwellMenu
        menu.addItem(dwell)

        menu.addItem(.separator())
        menu.addItem(menuItem("Recalibrate…", #selector(recalibrate), on: false))
        menu.addItem(.separator())
        menu.addItem(menuItem("Quit Aerogaze", #selector(quit), on: false))
    }

    private func menuItem(_ title: String, _ action: Selector, on: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    private func changed(_ name: String, _ value: Bool) {
        settings.save()
        apply()
        log("\(name) \(value ? "on" : "off")")
    }

    @objc private func toggleEnabled() {
        settings.enabled.toggle()
        if settings.enabled { statusText = "Tracking" }
        changed("tracking", settings.enabled)
    }

    @objc private func toggleFocus() {
        settings.switchFocus.toggle()
        current = nil
        changed("focus switching", settings.switchFocus)
    }

    @objc private func setOverlay(_ sender: NSMenuItem) {
        guard let mode = (sender.representedObject as? String).flatMap(OverlayMode.init) else { return }
        settings.overlay = mode
        settings.save()
        apply()
        log("overlay \(mode.rawValue)")
    }

    @objc private func toggleLearn() {
        settings.learn.toggle()
        changed("learning", settings.learn)
    }

    @objc private func setDwell(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        settings.dwell = value
        settings.save()
        log("dwell \(value)s")
    }

    @objc private func recalibrate() {
        startCalibration()
    }

    @objc private func quit() {
        save()
        tracker?.stop()
        log("quit")
        exit(0)
    }
}
