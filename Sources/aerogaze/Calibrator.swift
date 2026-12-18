import AppKit

final class Calibrator {
    private let options: Options
    private var tracker: HeadTracker?
    private var screens: [NSScreen] = []
    private var index = 0
    private var samples: [HeadPose] = []
    private var collecting = false
    private var results: [MonitorPose] = []
    private var panel: NSPanel?
    private var label: NSTextField?

    init(options: Options) {
        self.options = options
    }

    func start() -> Never {
        guard HeadTracker.requestAccess() else {
            fail("camera access denied; allow Aerogaze in System Settings > Privacy & Security > Camera")
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        do {
            tracker = try HeadTracker(fps: options.fps, camera: options.camera) { [weak self] pose in
                DispatchQueue.main.async {
                    guard let self, self.collecting, let pose else { return }
                    self.samples.append(pose)
                }
            }
        } catch {
            fail("\(error)")
        }
        tracker?.start()
        log("calibrating with \(tracker?.deviceName ?? "camera")")

        screens = NSScreen.screens
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.next() }
        app.run()
        exit(0)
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
        tracker?.stop()
        guard results.count == screens.count else {
            fail("calibration incomplete, nothing saved")
        }

        for (i, a) in results.enumerated() {
            for b in results[(i + 1)...] {
                let gap = a.pose.distance(to: b.pose)
                if gap < 2 * (a.spread + b.spread) + options.margin {
                    log(String(format: "warning: %@ and %@ are only %.1f degrees apart; turn your head more when calibrating", a.name, b.name, gap))
                }
            }
        }

        do {
            try Calibration(camera: tracker?.deviceName ?? "", monitors: results).save()
        } catch {
            fail("cannot save calibration: \(error)")
        }
        log("saved \(Calibration.url.path)")
        exit(0)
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
