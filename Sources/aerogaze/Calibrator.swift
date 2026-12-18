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
        results.append(MonitorPose(name: name, yaw: center.yaw, pitch: center.pitch, spread: spread))
        log(String(format: "%@: yaw %.1f pitch %.1f spread %.1f (%d samples)", name, center.yaw, center.pitch, spread, samples.count))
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
