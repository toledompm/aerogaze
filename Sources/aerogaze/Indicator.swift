import AppKit

final class Indicator {
    enum State { case idle, candidate, focused, noFace }

    private var panels: [NSPanel] = []
    private var views: [String: IndicatorView] = [:]

    init() {
        for screen in NSScreen.screens {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.setFrame(screen.frame, display: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.hasShadow = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let view = IndicatorView(frame: NSRect(origin: .zero, size: screen.frame.size))
            panel.contentView = view
            panel.orderFrontRegardless()

            panels.append(panel)
            views[screen.localizedName] = view
        }
    }

    func show(head: HeadPose, ranked: [(monitor: MonitorPose, distance: Double)], candidate: String?, current: String?, learning: String?) {
        for (monitor, distance) in ranked {
            guard let view = views[monitor.name] else { continue }
            if monitor.name == current {
                view.state = .focused
            } else if monitor.name == candidate {
                view.state = .candidate
            } else {
                view.state = .idle
            }
            var lines = [
                String(format: "%@  %.1f°", monitor.name, distance),
                String(format: "head %.1f / %.1f   cal %.1f / %.1f", head.yaw, head.pitch, monitor.yaw, monitor.pitch),
            ]
            if monitor.name == learning { lines.append("learning") }
            view.text = lines.joined(separator: "\n")
        }
    }

    func close() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
        views = [:]
    }

    func showNoFace() {
        for view in views.values {
            view.state = .noFace
            view.text = "no face"
        }
    }
}

final class IndicatorView: NSView {
    var state = Indicator.State.idle { didSet { if state != oldValue { needsDisplay = true } } }
    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        let accent: NSColor?
        switch state {
        case .focused: accent = .systemGreen
        case .candidate: accent = .systemYellow
        case .noFace: accent = .systemRed
        case .idle: accent = nil
        }

        if let accent, state != .noFace {
            accent.withAlphaComponent(0.9).setStroke()
            let border = NSBezierPath(rect: bounds.insetBy(dx: 6, dy: 6))
            border.lineWidth = 12
            border.stroke()
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .semibold),
            .foregroundColor: accent == nil || state == .noFace ? NSColor.white : NSColor.black,
            .paragraphStyle: paragraph,
        ])
        let size = label.boundingRect(with: NSSize(width: bounds.width - 80, height: 400), options: [.usesLineFragmentOrigin]).size
        let box = NSRect(
            x: bounds.midX - size.width / 2 - 18,
            y: bounds.maxY - size.height - 90,
            width: size.width + 36,
            height: size.height + 20
        )
        (accent ?? .darkGray).withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
        label.draw(with: box.insetBy(dx: 18, dy: 10), options: [.usesLineFragmentOrigin])
    }
}
