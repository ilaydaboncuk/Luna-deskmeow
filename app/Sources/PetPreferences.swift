import Foundation

struct PetPreferences {
    static let sizes = [64, 96, 128]
    static let defaultGroundOffset = 0
    static let groundOffsets = -32...32

    private let defaults: UserDefaults

    static func defaults(forBundleIdentifier identifier: String?) -> UserDefaults {
        guard let identifier,
              identifier.hasPrefix("com.freakme83.deskloaf.character.") else { return .standard }
        return UserDefaults(suiteName: identifier) ?? .standard
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "characterHeight": 96, "activityLevel": ActivityLevel.normal.rawValue,
            "autonomousMode": true, "petHidden": false, "groundOffset": Self.defaultGroundOffset
        ])
    }

    var height: Int {
        get {
            let height = defaults.integer(forKey: "characterHeight")
            return Self.sizes.contains(height) ? height : 96
        }
        nonmutating set {
            if Self.sizes.contains(newValue) { defaults.set(newValue, forKey: "characterHeight") }
        }
    }

    var level: ActivityLevel {
        get { ActivityLevel(rawValue: defaults.string(forKey: "activityLevel") ?? "") ?? .normal }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "activityLevel") }
    }

    var autonomous: Bool {
        get { defaults.bool(forKey: "autonomousMode") }
        nonmutating set { defaults.set(newValue, forKey: "autonomousMode") }
    }

    var hidden: Bool {
        get { defaults.bool(forKey: "petHidden") }
        nonmutating set { defaults.set(newValue, forKey: "petHidden") }
    }

    var groundOffset: Int {
        get { Self.clampOffset(defaults.integer(forKey: "groundOffset")) }
        nonmutating set { defaults.set(Self.clampOffset(newValue), forKey: "groundOffset") }
    }

    private static func clampOffset(_ value: Int) -> Int {
        min(max(value, groundOffsets.lowerBound), groundOffsets.upperBound)
    }
}
