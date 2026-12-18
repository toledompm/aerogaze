import Vision

struct EyeFeatures {
    let openness: Double
    let pupilX: Double
    let pupilY: Double
    let width: Double

    init(openness: Double, pupilX: Double, pupilY: Double, width: Double) {
        self.openness = openness
        self.pupilX = pupilX
        self.pupilY = pupilY
        self.width = width
    }

    init?(face: VNFaceObservation, imageSize: CGSize) {
        guard let landmarks = face.landmarks else { return nil }
        var best: EyeFeatures?
        for (eye, pupil) in [(landmarks.leftEye, landmarks.leftPupil), (landmarks.rightEye, landmarks.rightPupil)] {
            guard let eye, let pupil, eye.pointCount >= 4, pupil.pointCount >= 1 else { continue }
            let outline = eye.pointsInImage(imageSize: imageSize)
            let xs = outline.map { Double($0.x) }
            let ys = outline.map { Double($0.y) }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
                  maxX - minX > 0, maxY - minY > 0 else { continue }
            let center = pupil.pointsInImage(imageSize: imageSize)[0]
            let candidate = EyeFeatures(
                openness: (maxY - minY) / (maxX - minX),
                pupilX: (Double(center.x) - minX) / (maxX - minX),
                pupilY: (Double(center.y) - minY) / (maxY - minY),
                width: maxX - minX
            )
            if candidate.width > best?.width ?? 0 { best = candidate }
        }
        guard let best else { return nil }
        self = best
    }

    func blended(with other: EyeFeatures, weight: Double) -> EyeFeatures {
        EyeFeatures(
            openness: openness * (1 - weight) + other.openness * weight,
            pupilX: pupilX * (1 - weight) + other.pupilX * weight,
            pupilY: pupilY * (1 - weight) + other.pupilY * weight,
            width: other.width
        )
    }

    var summary: String {
        String(format: "eye open %.2f  pupil %.2f/%.2f  %.0fpx", openness, pupilX, pupilY, width)
    }
}
