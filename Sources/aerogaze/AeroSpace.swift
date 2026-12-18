import Foundation

enum AeroSpace {
    private static let binary = ["/opt/homebrew/bin/aerospace", "/usr/local/bin/aerospace"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static func focusMonitor(_ name: String) {
        let pattern = "^\(NSRegularExpression.escapedPattern(for: name))$"
        let process = Process()
        if let binary {
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["focus-monitor", pattern]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["aerospace", "focus-monitor", pattern]
        }
        process.terminationHandler = { finished in
            if finished.terminationStatus != 0 {
                log("aerospace focus-monitor \(name) exited \(finished.terminationStatus)")
            }
        }
        do {
            try process.run()
        } catch {
            log("cannot run aerospace: \(error)")
        }
    }
}
