import AVFoundation
import Vision

struct HeadPose {
    let yaw: Double
    let pitch: Double
    var eyes: EyeFeatures? = nil

    func distance(to other: HeadPose) -> Double {
        hypot(yaw - other.yaw, pitch - other.pitch)
    }
}

final class HeadTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "aerogaze.camera")
    private let interval: TimeInterval
    private let onPose: (HeadPose?) -> Void
    private var lastFrame = Date.distantPast
    let deviceName: String

    static func availableDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        ).devices
    }

    static func requestAccess() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            let done = DispatchSemaphore(value: 0)
            var granted = false
            AVCaptureDevice.requestAccess(for: .video) { result in
                granted = result
                done.signal()
            }
            done.wait()
            return granted
        default:
            return false
        }
    }

    init(fps: Double, camera: String?, onPose: @escaping (HeadPose?) -> Void) throws {
        let devices = Self.availableDevices()
        let device: AVCaptureDevice?
        if let camera {
            device = devices.first { $0.localizedName.localizedCaseInsensitiveContains(camera) }
        } else {
            device = devices.first { $0.deviceType == .builtInWideAngleCamera } ?? devices.first
        }
        guard let device else {
            throw AerogazeError("no camera found\(camera.map { " matching \($0)" } ?? "")")
        }

        self.interval = 1 / fps
        self.onPose = onPose
        self.deviceName = device.localizedName
        super.init()

        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)

        session.beginConfiguration()
        for preset in [AVCaptureSession.Preset.hd1280x720, .vga640x480, .medium, .low] where session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
            break
        }
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw AerogazeError("cannot read frames from \(device.localizedName)")
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
    }

    func start() {
        queue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastFrame) >= interval, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now

        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        do {
            try handler.perform([request])
        } catch {
            onPose(nil)
            return
        }

        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let yaw = face.yaw?.doubleValue, let pitch = face.pitch?.doubleValue else {
            onPose(nil)
            return
        }

        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = [face]
        try? handler.perform([landmarks])
        let imageSize = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        let eyes = landmarks.results?.first.flatMap { EyeFeatures(face: $0, imageSize: imageSize) }

        onPose(HeadPose(yaw: yaw * 180 / .pi, pitch: pitch * 180 / .pi, eyes: eyes))
    }
}

struct AerogazeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
