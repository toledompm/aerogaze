import Foundation

struct MonitorPose: Codable {
    let name: String
    var yaw: Double
    var pitch: Double
    let spread: Double
    var eyes: EyeStats? = nil

    var pose: HeadPose { HeadPose(yaw: yaw, pitch: pitch) }
}

struct Calibration: Codable {
    let camera: String
    var monitors: [MonitorPose]

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/aerogaze/calibration.json")

    static func load() throws -> Calibration {
        try JSONDecoder().decode(Calibration.self, from: Data(contentsOf: url))
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url, options: .atomic)
    }

    func ranked(_ pose: HeadPose) -> [(monitor: MonitorPose, distance: Double)] {
        monitors
            .map { ($0, $0.pose.distance(to: pose)) }
            .sorted { $0.1 < $1.1 }
    }
}

struct EyeStats: Codable {
    let openness: Double
    let pupilX: Double
    let pupilY: Double
}

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    let middle = sorted.count / 2
    return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
}
