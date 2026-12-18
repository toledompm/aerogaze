import CoreGraphics
import Foundation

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
        dispatchMain()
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
            return
        }
        if !faceVisible { log("face back in view") }
        faceVisible = true

        let previous = smoothed ?? pose
        let head = HeadPose(yaw: previous.yaw * 0.5 + pose.yaw * 0.5, pitch: previous.pitch * 0.5 + pose.pitch * 0.5)
        smoothed = head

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
        guard target != current, Date().timeIntervalSince(candidateSince) >= options.dwell else { return }

        if mode == .run {
            let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            guard sinceKey >= options.typingHoldoff else { return }
            AeroSpace.focusMonitor(target)
        }
        current = target
        log("looking at \(target)")
    }
}
