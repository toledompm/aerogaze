import AppKit

final class Daemon {
    enum Mode { case watch, run }

    private let options: Options
    private let mode: Mode
    private var calibration: Calibration?
    private var tracker: HeadTracker?
    private var smoothed: HeadPose?
    private var current: String?
    private var candidate: String?
    private var candidateSince = Date()
    private var paused = false
    private var faceVisible = true
    private var pauseSignal: DispatchSourceSignal?
    private var indicator: Indicator?
    private var lastSave = Date()
    private var adapted = false
    private let learningRate = 0.05
    private let pointerEvents: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel]

    init(options: Options, mode: Mode) {
        self.options = options
        self.mode = mode
    }

    func start() -> Never {
        calibration = try? Calibration.load()
        if mode == .run, calibration == nil {
            fail("no calibration at \(Calibration.url.path); run `aerogaze calibrate` first")
        }
        guard HeadTracker.requestAccess() else {
            fail("camera access denied; allow Aerogaze in System Settings > Privacy & Security > Camera")
        }

        do {
            tracker = try HeadTracker(fps: options.fps, camera: options.camera) { [weak self] pose in
                DispatchQueue.main.async { self?.handle(pose) }
            }
        } catch {
            fail("\(error)")
        }

        if mode == .run { listenForPause() }
        tracker?.start()
        log("\(mode == .run ? "running" : "watching") with \(tracker?.deviceName ?? "camera")\(calibration == nil ? ", no calibration yet" : "")")

        guard mode == .watch || options.overlay else { dispatchMain() }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        indicator = Indicator()
        app.run()
        exit(0)
    }

    private func listenForPause() {
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in self?.togglePause() }
        source.resume()
        pauseSignal = source
    }

    private func togglePause() {
        paused.toggle()
        current = nil
        candidate = nil
        smoothed = nil
        if paused { tracker?.stop() } else { tracker?.start() }
        log(paused ? "paused" : "resumed")
    }

    private func handle(_ pose: HeadPose?) {
        guard !paused else { return }
        guard let pose else {
            if faceVisible { log("no face in view") }
            faceVisible = false
            candidate = nil
            indicator?.showNoFace()
            return
        }
        if !faceVisible { log("face back in view") }
        faceVisible = true

        let previous = smoothed ?? pose
        let head = HeadPose(yaw: previous.yaw * 0.5 + pose.yaw * 0.5, pitch: previous.pitch * 0.5 + pose.pitch * 0.5)
        smoothed = head

        let learning = adapt(to: head)
        guard let calibration else {
            print(String(format: "yaw %6.1f  pitch %6.1f", head.yaw, head.pitch))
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
            print(String(format: "yaw %6.1f  pitch %6.1f  | %@  -> %@", head.yaw, head.pitch, distances, target))
        }

        if target != candidate {
            candidate = target
            candidateSince = Date()
        }
        indicator?.show(head: head, ranked: ranked, candidate: candidate, current: current, learning: learning)
        guard target != current, Date().timeIntervalSince(candidateSince) >= options.dwell else { return }

        if mode == .run {
            let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            guard sinceKey >= options.typingHoldoff else { return }
            AeroSpace.focusMonitor(target)
        }
        current = target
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
            lastSave = Date()
            adapted = false
            let summary = calibration.monitors.map { String(format: "%@ %.1f/%.1f", $0.name, $0.yaw, $0.pitch) }.joined(separator: "  ")
            log("calibration adapted: \(summary)")
        } catch {
            log("cannot save calibration: \(error)")
        }
    }
}
