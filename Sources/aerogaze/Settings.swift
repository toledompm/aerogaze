import Foundation

struct Settings {
    var enabled = true
    var switchFocus = true
    var overlay = false
    var learn = true
    var dwell = 0.4

    static let dwellChoices = [0.25, 0.4, 0.6, 0.8, 1.0]

    static func load(options: Options) -> Settings {
        let defaults = UserDefaults.standard
        var settings = Settings()
        if defaults.object(forKey: "enabled") != nil { settings.enabled = defaults.bool(forKey: "enabled") }
        if defaults.object(forKey: "switchFocus") != nil { settings.switchFocus = defaults.bool(forKey: "switchFocus") }
        if defaults.object(forKey: "overlay") != nil { settings.overlay = defaults.bool(forKey: "overlay") }
        if defaults.object(forKey: "learn") != nil { settings.learn = defaults.bool(forKey: "learn") }
        if defaults.object(forKey: "dwell") != nil { settings.dwell = defaults.double(forKey: "dwell") }
        if options.overlay { settings.overlay = true }
        if let dwell = options.dwell { settings.dwell = dwell }
        return settings
    }

    static func watch(options: Options) -> Settings {
        Settings(enabled: true, switchFocus: false, overlay: true, learn: true, dwell: options.dwell ?? 0.4)
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(enabled, forKey: "enabled")
        defaults.set(switchFocus, forKey: "switchFocus")
        defaults.set(overlay, forKey: "overlay")
        defaults.set(learn, forKey: "learn")
        defaults.set(dwell, forKey: "dwell")
    }
}
