import AppKit

final class CalibrationSession {
    private let options: Options
    private let camera: String
    private let completion: (Result<Calibration, AerogazeError>) -> Void
    private var screens: [NSScreen] = []
    private var index = 0
    private var samples: [HeadPose] = []
    private var collecting = false
    private var results: [MonitorPose] = []
    private var recorded: [String: [HeadPose]] = [:]
    private var panel: NSPanel?
    private var label: NSTextField?

    init(options: Options, camera: String, completion: @escaping (Result<Calibration, AerogazeError>) -> Void) {
        self.options = options
        self.camera = camera
        self.completion = completion
    }

    func start() {
        screens = NSScreen.screens
        log("calibrating with \(camera)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.next() }
    }

    func feed(_ pose: HeadPose?) {
        guard collecting, let pose else { return }
        samples.append(pose)
    }

    private func next() {
        panel?.orderOut(nil)
        panel = nil
        guard index < screens.count else {
            finish()
            return
        }

        let screen = screens[index]
        show(on: screen, text: "Look here\n\(screen.localizedName)")
        log("look at \(screen.localizedName)")
        samples = []

        DispatchQueue.main.asyncAfter(deadline: .now() + options.settle) {
            self.label?.stringValue = "Hold still\n\(screen.localizedName)"
            self.collecting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + self.options.sample) {
                self.collecting = false
                self.record(screen)
                self.index += 1
                self.next()
            }
        }
    }

    private func record(_ screen: NSScreen) {
        let name = screen.localizedName
        guard samples.count >= 5 else {
            log("only \(samples.count) face samples for \(name); keep your face in view of the camera")
            return
        }
        let center = HeadPose(yaw: median(samples.map(\.yaw)), pitch: median(samples.map(\.pitch)))
        let spread = median(samples.map { $0.distance(to: center) })
        let eyes = samples.compactMap(\.eyes)
        var stats: EyeStats?
        if eyes.count >= 5 {
            stats = EyeStats(openness: median(eyes.map(\.openness)), pupilX: median(eyes.map(\.pupilX)), pupilY: median(eyes.map(\.pupilY)))
        }
        results.append(MonitorPose(name: name, yaw: center.yaw, pitch: center.pitch, spread: spread, eyes: stats))
        recorded[name] = samples
        log(String(format: "%@: yaw %.1f pitch %.1f spread %.1f (%d samples)", name, center.yaw, center.pitch, spread, samples.count))
        if let stats {
            log(String(format: "%@: eye open %.2f pupil %.2f/%.2f, eye %.0fpx wide (%d samples with eyes)", name, stats.openness, stats.pupilX, stats.pupilY, median(eyes.map(\.width)), eyes.count))
        } else {
            log("\(name): eyes found in only \(eyes.count) samples")
        }
    }

    private func finish() {
        guard results.count == screens.count else {
            completion(.failure(AerogazeError("calibration incomplete, nothing saved")))
            return
        }

        for (i, a) in results.enumerated() {
            for b in results[(i + 1)...] {
                let gap = a.pose.distance(to: b.pose)
                if gap < 2 * (a.spread + b.spread) + options.margin {
                    log(String(format: "warning: %@ and %@ are only %.1f degrees apart; turn your head more when calibrating", a.name, b.name, gap))
                }
            }
        }

        reportSeparation()

        let calibration = Calibration(camera: camera, monitors: results)
        do {
            try calibration.save()
        } catch {
            completion(.failure(AerogazeError("cannot save calibration: \(error)")))
            return
        }
        log("saved \(Calibration.url.path)")
        completion(.success(calibration))
    }

    private func reportSeparation() {
        let signals: [(String, (HeadPose) -> Double?)] = [
            ("yaw", { $0.yaw }),
            ("pitch", { $0.pitch }),
            ("eye open", { $0.eyes?.openness }),
            ("pupil x", { $0.eyes?.pupilX }),
            ("pupil y", { $0.eyes?.pupilY }),
        ]
        log("separation per signal (difference over noise; above 2 separates cleanly, below 1 does not):")
        let names = results.map(\.name)
        for (i, a) in names.enumerated() {
            for b in names[(i + 1)...] {
                let scores = signals.map { label, value -> String in
                    let first = recorded[a, default: []].compactMap(value)
                    let second = recorded[b, default: []].compactMap(value)
                    guard first.count >= 5, second.count >= 5 else { return "\(label) n/a" }
                    let centerA = median(first), centerB = median(second)
                    let noise = median(first.map { abs($0 - centerA) }) + median(second.map { abs($0 - centerB) })
                    return String(format: "%@ %.1f", label, abs(centerA - centerB) / max(noise, 1e-6))
                }
                log("  \(a) vs \(b): \(scores.joined(separator: "  "))")
            }
        }
    }

    private func show(on screen: NSScreen, text: String) {
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(screen.frame, display: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.65)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 72, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false

        let content = panel.contentView!
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])

        panel.orderFrontRegardless()
        self.panel = panel
        self.label = label
    }
}

private var commandLineTracker: HeadTracker?
private var commandLineSession: CalibrationSession?

func calibrateFromCommandLine(_ options: Options) -> Never {
    guard HeadTracker.requestAccess() else { fail(cameraDenied) }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    do {
        commandLineTracker = try HeadTracker(fps: options.fps, camera: options.camera) { pose in
            DispatchQueue.main.async { commandLineSession?.feed(pose) }
        }
    } catch {
        fail("\(error)")
    }

    commandLineSession = CalibrationSession(options: options, camera: commandLineTracker?.deviceName ?? "") { result in
        switch result {
        case .success: exit(0)
        case .failure(let error): fail(error.description)
        }
    }
    commandLineTracker?.start()
    commandLineSession?.start()
    app.run()
    exit(0)
}

let cameraDenied = "camera access denied; allow Aerogaze in System Settings > Privacy & Security > Camera"
