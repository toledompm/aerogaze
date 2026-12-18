import Foundation

struct Options {
    var camera: String?
    var fps = 10.0
    var dwell: Double?
    var margin = 4.0
    var typingHoldoff = 0.5
    var settle = 1.2
    var sample = 2.0
    var overlay = false

    static func parse(_ args: [String]) -> Options {
        var options = Options()
        var index = 0

        func value() -> String {
            index += 1
            guard index < args.count else { fail("missing value for \(args[index - 1])") }
            return args[index]
        }

        func number() -> Double {
            let raw = value()
            guard let parsed = Double(raw), parsed >= 0 else { fail("invalid value \(raw) for \(args[index - 1])") }
            return parsed
        }

        while index < args.count {
            switch args[index] {
            case "--camera": options.camera = value()
            case "--fps": options.fps = max(1, number())
            case "--dwell": options.dwell = number()
            case "--margin": options.margin = number()
            case "--typing-holdoff": options.typingHoldoff = number()
            case "--settle": options.settle = number()
            case "--sample": options.sample = max(0.5, number())
            case "--overlay": options.overlay = true
            default: fail("unknown option \(args[index])")
            }
            index += 1
        }
        return options
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("aerogaze: \(message)\n".utf8))
    exit(1)
}

func log(_ message: String) {
    let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withTime, .withColonSeparatorInTime])
    print("\(stamp) \(message)")
}
