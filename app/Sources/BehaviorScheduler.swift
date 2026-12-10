import CoreGraphics
import Foundation
import CoreFoundation

enum ActivityLevel: String, CaseIterable {
    case calm, normal, active
}

struct BehaviorProfile: Decodable {
    struct LevelMultipliers: Decodable {
        let calm: Double
        let normal: Double
        let active: Double

        func value(for level: ActivityLevel, fallback: Double) -> Double {
            switch level { case .calm: calm; case .normal: normal; case .active: active }
        }
    }
    let seatedSeconds: ClosedRange<Double>
    let sleepSeconds: ClosedRange<Double>
    let loafSeconds: ClosedRange<Double>?
    let stretchAfterWakeChance: Double
    let yawnCooldownSeconds: Double
    let walkCycles: ClosedRange<Int>
    let walkSourcePixelsPerSecond: Double
    let walkWeight: Double
    let sleepWeight: Double
    let seatedNextWalkWeight: Double?
    let seatedNextLoafWeight: Double?
    let seatedNextSleepWeight: Double?
    let loafNextSeatedWeight: Double?
    let loafNextSleepWeight: Double?
    let sleepNextSeatedWeight: Double?
    let sleepNextLoafWeight: Double?
    let sleepLoafRepeatWindow: Int?
    let activityLevelMultipliers: [String: LevelMultipliers]?
    let yawnWeight: Double
    /// Optional: the pet's name, shown in the menu bar.
    var name: String? = nil
    /// Optional: begin each launch asleep (needs the sleep set).
    var startAsleep: Bool? = nil
    /// Optional: let the pet jump onto and off the front window by itself.
    var exploreWindows: Bool? = nil

    static let standard = Self(seatedSeconds: 20...90, sleepSeconds: 60...300, loafSeconds: nil,
                               stretchAfterWakeChance: 0.6, yawnCooldownSeconds: 240,
                               walkCycles: 3...12, walkSourcePixelsPerSecond: 180,
                               walkWeight: 50, sleepWeight: 40,
                               seatedNextWalkWeight: nil, seatedNextLoafWeight: nil,
                               seatedNextSleepWeight: nil, loafNextSeatedWeight: nil,
                               loafNextSleepWeight: nil, sleepNextSeatedWeight: nil,
                               sleepNextLoafWeight: nil, sleepLoafRepeatWindow: nil,
                               activityLevelMultipliers: nil, yawnWeight: 10)

    static func load(beside runtime: URL) throws -> Self {
        let url = runtime.deletingLastPathComponent().appendingPathComponent("behavior.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return .standard }
        let data = try Data(contentsOf: url)
        try validateOptionalFields(in: data, url: url)
        let profile: Self
        do {
            profile = try JSONDecoder().decode(Self.self, from: data)
        } catch {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path,
                NSLocalizedDescriptionKey: "Invalid behavior.json field or type: \(error)"])
        }
        let weights: [Double] = [profile.walkWeight, profile.sleepWeight, profile.yawnWeight,
            profile.seatedNextWalkWeight ?? 0, profile.seatedNextLoafWeight ?? 0,
            profile.seatedNextSleepWeight ?? 0, profile.loafNextSeatedWeight ?? 0,
            profile.loafNextSleepWeight ?? 0, profile.sleepNextSeatedWeight ?? 0,
            profile.sleepNextLoafWeight ?? 0]
        guard profile.seatedSeconds.lowerBound >= 1, profile.sleepSeconds.lowerBound >= 1,
              profile.seatedSeconds.upperBound.isFinite, profile.sleepSeconds.upperBound.isFinite,
              (0...1).contains(profile.stretchAfterWakeChance),
              profile.yawnCooldownSeconds.isFinite, profile.yawnCooldownSeconds >= 0,
              (1...100).contains(profile.walkCycles.lowerBound),
              (1...100).contains(profile.walkCycles.upperBound),
              (1...1000).contains(profile.walkSourcePixelsPerSecond),
              weights.allSatisfy({ (0...1000).contains($0) }),
              profile.walkWeight + profile.sleepWeight + profile.yawnWeight > 0
        else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path,
                NSLocalizedDescriptionKey: "Invalid behavior.json base duration, movement, or transition weight."])
        }
        return profile
    }

    private static func validateOptionalFields(in data: Data, url: URL) throws {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        func fail(_ field: String, _ reason: String) throws -> Never {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path,
                NSLocalizedDescriptionKey: "Invalid behavior.json field \(field): \(reason)."])
        }
        if let raw = object["loafSeconds"], !(raw is NSNull) {
            guard let values = raw as? [NSNumber], values.count == 2,
                  values.allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() }) else {
                try fail("loafSeconds", "expected exactly two numbers")
            }
            let low = values[0].doubleValue, high = values[1].doubleValue
            guard low.isFinite, high.isFinite, low >= 1, low <= high else { try fail("loafSeconds", "expected a finite ordered range with lower bound >= 1") }
        }
        if let raw = object["sleepLoafRepeatWindow"], !(raw is NSNull) {
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), (2...32).contains(value.intValue), value.doubleValue == Double(value.intValue) else {
                try fail("sleepLoafRepeatWindow", "expected an integer from 2 through 32")
            }
        }
        if let raw = object["activityLevelMultipliers"], !(raw is NSNull) {
            guard let sections = raw as? [String: Any] else { try fail("activityLevelMultipliers", "expected an object") }
            for (name, rawLevels) in sections {
                guard ["seated", "loaf", "sleep"].contains(name) else { try fail("activityLevelMultipliers.\(name)", "unknown scheduler section") }
                guard let levels = rawLevels as? [String: Any], Set(levels.keys) == Set(["calm", "normal", "active"]) else {
                    try fail("activityLevelMultipliers.\(name)", "expected calm, normal, and active values")
                }
                for level in ["calm", "normal", "active"] {
                    guard let number = levels[level] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite, (0.1...10).contains(number.doubleValue) else {
                        try fail("activityLevelMultipliers.\(name).\(level)", "expected a finite value from 0.1 through 10")
                    }
                }
            }
        }
    }
}

struct PetRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64 = .random(in: .min ... .max)) { state = seed }

    mutating func next() -> UInt64 {
        // SplitMix64 uses a fixed sequence for each seed, including zero.
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

struct BehaviorScheduler {
    enum Action: Equatable { case walk(Direction, destination: CGFloat), sleep, loaf, seated, yawn }
    private enum Kind { case walk, sleep, loaf, seated, yawn }

    let profile: BehaviorProfile
    private let capabilities: PetPlayer.Capabilities
    private var random: PetRandom
    private var last: Kind?
    private var nextYawn: TimeInterval = 0
    private var recentRest: [Kind] = []

    init(profile: BehaviorProfile, capabilities: PetPlayer.Capabilities, seed: UInt64 = .random(in: .min ... .max)) {
        self.profile = profile
        self.capabilities = capabilities
        random = PetRandom(seed: seed)
    }

    mutating func seatedDelay(level: ActivityLevel) -> TimeInterval {
        Double.random(in: profile.seatedSeconds, using: &random)
            * multiplier("seated", level: level, fallback: level == .calm ? 1.35 : level == .active ? 0.7 : 1)
    }

    mutating func loafDelay(level: ActivityLevel) -> TimeInterval {
        let range = profile.loafSeconds ?? 60...240
        return Double.random(in: range, using: &random)
            * multiplier("loaf", level: level, fallback: level == .calm ? 1.25 : level == .active ? 0.75 : 1)
    }

    mutating func sleepDelay(level: ActivityLevel = .normal) -> TimeInterval {
        return Double.random(in: profile.sleepSeconds, using: &random)
            * multiplier("sleep", level: level, fallback: level == .calm ? 1.2 : level == .active ? 0.8 : 1)
    }

    private func multiplier(_ state: String, level: ActivityLevel, fallback: Double) -> Double {
        profile.activityLevelMultipliers?[state]?.value(for: level, fallback: fallback) ?? fallback
    }

    mutating func recordRest(_ kind: String) {
        let mapped: Kind? = switch kind { case "loaf": .loaf; case "sleep": .sleep; case "seated": .seated; default: nil }
        guard let mapped else { return }
        recentRest.append(mapped)
        if recentRest.count > 4 { recentRest.removeFirst() }
    }

    mutating func shouldStretchAfterWake() -> Bool {
        capabilities.stretch && Double.random(in: 0..<1, using: &random) < profile.stretchAfterWakeChance
    }

    mutating func recordYawn(at time: TimeInterval) {
        if capabilities.yawn { nextYawn = time + profile.yawnCooldownSeconds }
    }

    mutating func choose(at time: TimeInterval, state: String = "seated", x: CGFloat, range: ClosedRange<CGFloat>,
                         rightStride: CGFloat, leftStride: CGFloat) -> Action? {
        let distance: [(Direction, CGFloat, CGFloat)] = [
            (.left, x - range.lowerBound, leftStride),
            (.right, range.upperBound - x, rightStride)
        ]
        let walkOptions = distance.compactMap { direction, available, stride -> (Direction, CGFloat, Int)? in
            guard stride > 0, available >= stride else { return nil }
            let limit = min(CGFloat(profile.walkCycles.upperBound), floor(available / stride))
            return (direction, stride, Int(limit))
        }
        let window = profile.sleepLoafRepeatWindow ?? 3
        let recent = recentRest.suffix(max(0, window))
        let repeatedCycle: Bool
        if state == "loaf" {
            repeatedCycle = recent.suffix(2).elementsEqual([.sleep, .loaf])
        } else {
            repeatedCycle = recent.suffix(2).elementsEqual([.loaf, .sleep])
        }
        let options: [(Kind, Double)]
        if state == "loaf" {
            options = [(.seated, profile.loafNextSeatedWeight ?? 60),
                       (.sleep, !capabilities.sleepLoaf || repeatedCycle ? 0 : profile.loafNextSleepWeight ?? 40)]
        } else if state == "sleep" {
            options = [(.seated, profile.sleepNextSeatedWeight ?? 60),
                       (.loaf, !capabilities.sleepLoaf || profile.loafSeconds == nil || repeatedCycle ? 0 : profile.sleepNextLoafWeight ?? 40)]
        } else {
            let loafEnabled = capabilities.loaf && profile.loafSeconds != nil
            options = [(.walk, walkOptions.isEmpty ? 0 : profile.seatedNextWalkWeight ?? profile.walkWeight),
                       (.loaf, loafEnabled ? profile.seatedNextLoafWeight ?? 0 : 0),
                       (.sleep, capabilities.sleep ? profile.seatedNextSleepWeight ?? profile.sleepWeight : 0),
                       (.yawn, capabilities.yawn && time >= nextYawn ? profile.yawnWeight : 0)]
                .filter { $0.0 != last && $0.1 > 0 }
        }
        let total = options.reduce(0) { $0 + $1.1 }
        guard total > 0 else {
            last = nil
            return nil
        }

        var roll = Double.random(in: 0..<total, using: &random)
        for (kind, weight) in options {
            if roll < weight {
                last = kind
                switch kind {
                case .walk:
                    let (direction, stride, limit) = walkOptions.randomElement(using: &random)!
                    let cycles = Int.random(in: min(profile.walkCycles.lowerBound, limit)...limit,
                                            using: &random)
                    let destination = x + direction.sign * stride * CGFloat(cycles)
                    return .walk(direction, destination: min(max(destination, range.lowerBound),
                                                             range.upperBound))
                case .sleep: return .sleep
                case .loaf: return .loaf
                case .seated: return .seated
                case .yawn:
                    recordYawn(at: time)
                    return .yawn
                }
            }
            roll -= weight
        }
        return nil
    }
}
