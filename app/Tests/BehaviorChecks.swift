import AppKit

extension PrototypeChecks {
    static func checkBehavior(_ library: SpriteLibrary) throws {
        let config = URL(fileURLWithPath: CommandLine.arguments[2])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.copyItem(at: config, to: directory.appendingPathComponent("behavior.json"))
        let profile = try BehaviorProfile.load(beside: directory.appendingPathComponent("runtime.json"))
        try expect(profile.seatedSeconds == 20...90 && profile.sleepSeconds == 60...300,
                   "Bundled profile should use the initial seated and sleep ranges.")
        try checkOptionalBehaviorBounds(config: config)
        try checkScheduler(profile, capabilities: try PetPlayer(library: library).capabilities)
        try checkLegacySleepFallback()
        try checkDestination(library)
        try checkOverrides(library, profile: profile)
        try checkPreferences()
        try checkCharacterPreferenceIsolation()
        let first = try simulate(library, profile: profile, level: .normal, seed: 42, hours: 24)
        let second = try simulate(library, profile: profile, level: .normal, seed: 42, hours: 24)
        let different = try simulate(library, profile: profile, level: .normal, seed: 43, hours: 24)
        try expect(first == second && first != different, "Behavior and blink timing must be seeded.")
        for level in ActivityLevel.allCases {
            for seed: UInt64 in [11, 42, 99] {
                _ = try simulate(library, profile: profile, level: level, seed: seed, hours: 24)
            }
        }
        print("PASS: legal autonomous transitions, seeded reproducibility, destinations, cooldowns, overrides, pause/resume, preferences, and 24-hour simulations for Calm/Normal/Active")
    }

    private static func checkOptionalBehaviorBounds(config: URL) throws {
        let source = try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as! [String: Any]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let runtime = directory.appendingPathComponent("runtime.json")
        func load(_ fields: [String: Any]) throws -> BehaviorProfile {
            var data = source
            for (key, value) in fields { data[key] = value }
            try JSONSerialization.data(withJSONObject: data).write(to: directory.appendingPathComponent("behavior.json"))
            return try BehaviorProfile.load(beside: runtime)
        }
        let lower = try load(["loafSeconds": [1, 1], "sleepLoafRepeatWindow": 2,
                              "activityLevelMultipliers": ["sleep": ["calm": 0.1, "normal": 1, "active": 10]]])
        try expect(lower.loafSeconds == 1...1 && lower.sleepLoafRepeatWindow == 2,
                   "Accept optional behavior lower boundaries.")
        let omitted = try load(["loafSeconds": NSNull(), "sleepLoafRepeatWindow": NSNull(),
                                "activityLevelMultipliers": NSNull()])
        try expect(omitted.loafSeconds == nil && omitted.sleepLoafRepeatWindow == nil
                   && omitted.activityLevelMultipliers == nil, "Preserve omitted optional behavior defaults.")
        let upper = try load(["sleepLoafRepeatWindow": 32])
        try expect(upper.sleepLoafRepeatWindow == 32, "Accept repeat-window upper boundary.")
        for (key, value, diagnostic): (String, Any, String) in [
            ("loafSeconds", [0, 2], "loafSeconds"),
            ("loafSeconds", [3, 2], "loafSeconds"),
            ("loafSeconds", [1], "loafSeconds"),
            ("loafSeconds", [1, 2, 3], "loafSeconds"),
            ("loafSeconds", [true, true], "loafSeconds"),
            ("sleepLoafRepeatWindow", 1, "sleepLoafRepeatWindow"),
            ("sleepLoafRepeatWindow", 33, "sleepLoafRepeatWindow"),
            ("sleepLoafRepeatWindow", 2.5, "sleepLoafRepeatWindow"),
            ("sleepLoafRepeatWindow", true, "sleepLoafRepeatWindow"),
            ("activityLevelMultipliers", ["walking": ["calm": 1, "normal": 1, "active": 1]], "activityLevelMultipliers.walking"),
            ("activityLevelMultipliers", ["sleep": ["calm": 0, "normal": 1, "active": 1]], "activityLevelMultipliers.sleep.calm"),
            ("activityLevelMultipliers", ["loaf": ["calm": 1, "normal": 1, "active": 11]], "activityLevelMultipliers.loaf.active"),
            ("activityLevelMultipliers", ["seated": ["normal": 1]], "activityLevelMultipliers.seated")
        ] {
            var reason: String?
            do { _ = try load([key: value]) }
            catch { reason = error.localizedDescription }
            try expect(reason?.contains(diagnostic) == true, "Expected diagnostic for \(diagnostic); got \(reason ?? "no error").")
        }
        print("PASS: optional behavior bounds, defaults, and 13 native rejection diagnostics")
    }

    private static func checkCharacterPreferenceIsolation() throws {
        let prefix = "com.freakme83.deskloaf.character.test-"
        let firstID = prefix + UUID().uuidString.lowercased()
        let secondID = prefix + UUID().uuidString.lowercased()
        let firstDefaults = PetPreferences.defaults(forBundleIdentifier: firstID)
        let secondDefaults = PetPreferences.defaults(forBundleIdentifier: secondID)
        let standard = UserDefaults.standard
        try expect(PetPreferences.defaults(forBundleIdentifier: "com.freakme83.deskloaf") === standard,
                   "Yoko must retain the original standard preference domain.")
        try expect(firstDefaults !== standard && secondDefaults !== standard,
                   "Generic preferences must not use the standard domain.")
        defer {
            firstDefaults.removePersistentDomain(forName: firstID)
            secondDefaults.removePersistentDomain(forName: secondID)
        }
        let first = PetPreferences(defaults: firstDefaults)
        let second = PetPreferences(defaults: secondDefaults)
        first.height = 128
        first.level = .calm
        second.height = 64
        second.level = .active
        let again = PetPreferences(defaults: PetPreferences.defaults(forBundleIdentifier: firstID))
        try expect(again.height == 128 && again.level == .calm && second.height == 64 && second.level == .active,
                   "Character preference suites must persist independently.")
        print("PASS: two generic UserDefaults suites are isolated; Yoko uses standard defaults")
    }

    private static func checkScheduler(_ profile: BehaviorProfile, capabilities: PetPlayer.Capabilities) throws {
        for level in ActivityLevel.allCases {
            var scheduler = BehaviorScheduler(profile: profile, capabilities: capabilities, seed: 35)
            for _ in 0..<100 {
                let fallback: Double = level == .calm ? 1.35 : level == .active ? 0.7 : 1
                let idle = scheduler.seatedDelay(level: level) / fallback
                try expect((20 - 1e-9...90 + 1e-9).contains(idle), "Idle outside activity level range.")
                try expect((60...300).contains(scheduler.sleepDelay()), "Sleep outside configured range.")
            }
        }

        var scheduler = BehaviorScheduler(profile: profile, capabilities: capabilities, seed: 71)
        scheduler.recordYawn(at: 10)
        var previous: String?
        for _ in 0..<200 {
            let action = scheduler.choose(at: 249.99, x: 540, range: 100...900,
                                          rightStride: 30, leftStride: 30)
            switch action {
            case .walk(let direction, let destination):
                try expect((100...900).contains(destination) && (destination - 540) * direction.sign > 0,
                           "A walk destination must be within the stage in the chosen direction.")
                try expect(previous != "walk", "A walk must not directly repeat.")
                previous = "walk"
            case .sleep:
                try expect(previous != "sleep", "Sleep must not directly repeat.")
                previous = "sleep"
            case .loaf: previous = "loaf"
            case .seated: previous = "seated"
            case .yawn: try expect(false, "Yawn should remain on cooldown.")
            case nil: try expect(false, "A standard-width stage should permit walk or sleep.")
            }
        }
        var yawnAfterCooldown = false
        for _ in 0..<200 {
            if scheduler.choose(at: 250, x: 540, range: 100...900,
                                rightStride: 30, leftStride: 30) == .yawn {
                yawnAfterCooldown = true
                break
            }
        }
        try expect(yawnAfterCooldown, "Yawn should be eligible when its cooldown expires.")
        var alternating = BehaviorScheduler(profile: profile, capabilities: capabilities, seed: 812)
        alternating.recordRest("loaf")
        alternating.recordRest("sleep")
        try expect(alternating.choose(at: 0, state: "sleep", x: 540, range: 100...900,
                                      rightStride: 30, leftStride: 30) != .loaf,
                   "Three-state alternating chain should be suppressed at sleep.")
        alternating.recordRest("seated")
        var allowedLoaf = false
        for _ in 0..<100 where !allowedLoaf {
            allowedLoaf = alternating.choose(at: 0, state: "sleep", x: 540, range: 100...900,
                                             rightStride: 30, leftStride: 30) == .loaf
        }
        try expect(allowedLoaf, "An intervening seated rest must break the alternating suffix.")
        let stretches = (0..<10_000).filter { _ in scheduler.shouldStretchAfterWake() }.count
        try expect((5800...6200).contains(stretches), "Waking stretch should occur roughly 60% of the time.")

        var narrow = BehaviorScheduler(profile: profile, capabilities: capabilities, seed: 35)
        for _ in 0..<50 {
            if case .walk = narrow.choose(at: 0, x: 15, range: 10...20, rightStride: 30, leftStride: 30) {
                try expect(false, "Skip walking when one full cycle cannot fit.")
            }
        }
    }

    private static func checkLegacySleepFallback() throws {
        let legacyURL = URL(fileURLWithPath: CommandLine.arguments[3])
        let legacy = try SpriteLibrary(metadataURL: legacyURL)
        let player = try PetPlayer(library: legacy, seed: 91)
        player.setStage(range: 100...900, scale: 0.25, initialX: 500)
        var profile = BehaviorProfile.standard
        profile = BehaviorProfile(seatedSeconds: profile.seatedSeconds, sleepSeconds: profile.sleepSeconds,
                                  loafSeconds: nil, stretchAfterWakeChance: 0,
                                  yawnCooldownSeconds: profile.yawnCooldownSeconds,
                                  walkCycles: profile.walkCycles,
                                  walkSourcePixelsPerSecond: profile.walkSourcePixelsPerSecond,
                                  walkWeight: 0, sleepWeight: 1, seatedNextWalkWeight: 0,
                                  seatedNextLoafWeight: nil, seatedNextSleepWeight: 1,
                                  loafNextSeatedWeight: nil, loafNextSleepWeight: nil,
                                  sleepNextSeatedWeight: 0, sleepNextLoafWeight: 1,
                                  sleepLoafRepeatWindow: nil, activityLevelMultipliers: nil, yawnWeight: 0)
        let session = PetSession(player: player, scheduler: BehaviorScheduler(profile: profile, capabilities: player.capabilities, seed: 92))
        for _ in 0..<4 {
            session.select(.sleep)
            session.advance(by: 5)
            try expect(player.isSleeping, "Legacy M1 sleep should start normally.")
            session.advance(by: 600)
            try expect(player.clipID != "loaf-idle" && player.clipID != "sleep-to-loaf"
                       && player.clipID != "seated-to-loaf",
                       "M1 runtime must never route into unsupported loaf clips.")
        }
    }

    private static func checkDestination(_ library: SpriteLibrary) throws {
        let player = try PetPlayer(library: library, seed: 9)
        player.setStage(range: 100...900, scale: 0.25, initialX: 500)
        for direction in Direction.allCases {
            let target = player.x + direction.sign * player.walkStride(direction) * 4
            player.select(.walk(direction), destination: target)
            player.advance(by: 5)
            try expect(player.isSeated && abs(player.x - target) < 0.000_001,
                       "The player must stop and sit at a planned destination.")
        }
        player.select(.walk(.right), destination: 720)
        player.advance(by: 0.8)
        player.setStage(range: 100...550, scale: 0.32)
        player.advance(by: 5)
        try expect(player.isSeated && player.x == 550, "Shrink the walk destination with the display.")
    }

    private static func checkOverrides(_ library: SpriteLibrary, profile: BehaviorProfile) throws {
        let player = try PetPlayer(library: library, seed: 10)
        player.setStage(range: 100...900, scale: 0.25, initialX: 500)
        let session = PetSession(player: player, scheduler: BehaviorScheduler(profile: profile, capabilities: player.capabilities, seed: 11))
        try expect((6...14).contains(session.nextUpdate ?? 0),
                   "Quiet idle should schedule its first blink without polling.")
        session.select(.sleep)
        session.advance(by: 5)
        try expect(player.isSleeping && session.manualActivity == .sleep, "Honor manual sleep.")
        session.advance(by: 83)
        try expect(player.isSleeping, "Keep manual sleep before the override expires.")
        session.advance(by: 10)
        try expect(player.isSeated && session.manualActivity == nil, "Resume autonomy after manual sleep.")
        let loafPlayer = try PetPlayer(library: library, seed: 11)
        loafPlayer.setStage(range: 100...900, scale: 0.25, initialX: 500)
        let loafSession = PetSession(player: loafPlayer, scheduler: BehaviorScheduler(profile: profile, capabilities: loafPlayer.capabilities, seed: 12))
        loafSession.select(.loaf)
        try expect(loafPlayer.clipID == "seated-to-loaf", "Manual Loaf should use the approved seated transition.")
        loafSession.advance(by: library.clips["seated-to-loaf"]!.duration + 0.1)
        try expect(loafPlayer.isLoafing && loafSession.manualActivity == .loaf,
                   "Manual Loaf should hold in its idle pose.")
        loafSession.select(.walk(.left))
        loafSession.advance(by: loafPlayer.timeToCycleEnd + 0.01)
        try expect(loafPlayer.clipID == "loaf-to-seated", "A manual walk from loaf must route through seated.")
        loafSession.advance(by: library.clips["loaf-to-seated"]!.duration + 0.1)
        try expect(loafPlayer.clipID == "stand-left", "Walking should start after loaf-to-seated completes.")
        session.select(.walk(.right))
        session.advance(by: 0.8)
        let position = player.x
        let frame = player.frameIndex
        let time = session.activeTime
        session.paused = true
        session.advance(by: 3600)
        try expect(player.x == position && player.frameIndex == frame && session.activeTime == time
                   && session.nextUpdate == nil, "Pause must freeze the player and scheduler.")
        session.hidden = true
        session.paused = false
        session.advance(by: 3600)
        try expect(player.x == position && session.nextUpdate == nil, "A hidden pet must remain suspended.")
        session.hidden = false
        session.advance(by: 0.2)
        try expect(player.x > position && session.activeTime - time < 0.21, "Resume without catching up.")
        session.toggleDemo()
        session.advance(by: 180)
        try expect(player.isDemo && session.manualActivity == nil, "Demo suppresses automation.")
        session.select(.yawn)
        try expect(!player.isDemo, "Manual selection overrides demo.")
        session.advance(by: 10)
        try expect(player.isSeated && session.manualActivity == nil, "One-shot override returns to idle.")
        session.setAutonomous(false)
        session.advance(by: 3600)
        try expect(player.isSeated, "Disabling autonomy should settle in manual idle.")
        session.paused = true
        session.select(.sleep)
        try expect(player.clipID == "seated-idle" && session.nextUpdate == nil,
                   "Selecting an activity while paused should keep the current pose.")
        session.paused = false
        try expect(player.clipID == "lie-down", "Resume should start the requested activity.")
        session.advance(by: 3600)
        try expect(player.isSleeping, "Manual loops hold when autonomy is off.")
        try expect(PlaybackClock.elapsed(since: 5, now: 3605, scheduledDelay: 0.1) == 0,
                   "A long suspension should discard overdue timer time.")
        try expect(abs(PlaybackClock.elapsed(since: 5, now: 5.12, scheduledDelay: 0.1) - 0.12) < 1e-9,
                   "Account for small ordinary timer delays.")
    }

    private static func checkPreferences() throws {
        let name = "DeskLoafChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let initial = PetPreferences(defaults: defaults)
        try expect(initial.autonomous && initial.height == 96 && initial.level == .normal
                   && !initial.hidden && initial.groundOffset == 0, "Unexpected fresh preferences.")
        initial.height = 128
        initial.level = .calm
        initial.autonomous = false
        initial.hidden = true
        initial.groundOffset = -7
        let reopened = PetPreferences(defaults: UserDefaults(suiteName: name)!)
        try expect(reopened.height == 128 && reopened.level == .calm && !reopened.autonomous
                   && reopened.hidden && reopened.groundOffset == -7, "Preferences must persist.")
        reopened.height = 64
        try expect(reopened.groundOffset == -7, "Height must not change the ground offset.")
        reopened.groundOffset = 200
        try expect(reopened.groundOffset == 32, "Clamp extreme offsets.")
        reopened.groundOffset = PetPreferences.defaultGroundOffset
        try expect(reopened.groundOffset == 0, "Reset ground offset.")
    }

    private static func simulate(_ library: SpriteLibrary, profile: BehaviorProfile,
                                 level: ActivityLevel, seed: UInt64, hours: Int) throws -> [String] {
        let player = try PetPlayer(library: library, seed: seed)
        player.setStage(range: 100...900, scale: 96 / library.referenceHeight, initialX: 500)
        let session = PetSession(player: player, scheduler: BehaviorScheduler(profile: profile, capabilities: player.capabilities, seed: seed), level: level)
        let legalNext: [String: Set<String>] = [
            "seated-idle": ["stand-right", "stand-left", "lie-down", "seated-to-loaf", "stretch", "yawn"],
            "seated-to-loaf": ["loaf-idle"], "loaf-idle": ["loaf-to-seated", "loaf-to-sleep"],
            "loaf-to-seated": ["seated-idle"], "loaf-to-sleep": ["sleeping-idle"],
            "sleeping-idle": ["wake-up", "sleep-to-loaf"], "sleep-to-loaf": ["loaf-idle"],
            "stand-right": ["walk-right"], "stand-left": ["walk-left"],
            "walk-right": ["sit-right"], "walk-left": ["sit-left"],
            "sit-right": ["seated-idle"], "sit-left": ["seated-idle"],
            "lie-down": ["sleeping-idle"],
            "wake-up": ["seated-idle"], "yawn": ["seated-idle"], "stretch": ["seated-idle"]
        ]
        var events: [String] = []
        var visited: Set<String> = ["seated-idle"]
        var lastYawn: TimeInterval?
        var ticks = 0
        var occupied: [String: Double] = ["seated": 0, "loaf": 0, "sleep": 0, "movement": 0, "other": 0]
        var walks = 0, yawns = 0, stretches = 0, transitionStarts = 0
        var restChain: [String] = []
        var pingPong = 0
        var maxAlternatingChain = 0
        while session.activeTime < Double(hours * 3600) {
            let before = player.clipID
            let delay = min(max(session.nextUpdate ?? 0, 0.001), Double(hours * 3600) - session.activeTime)
            let state: String
            if before == "loaf-idle" { state = "loaf" }
            else if before == "sleeping-idle" { state = "sleep" }
            else if before == "seated-idle" { state = "seated" }
            else if before.hasPrefix("walk-") || ["stand-left", "stand-right", "sit-left", "sit-right"].contains(before) { state = "movement" }
            else { state = "other" }
            occupied[state, default: 0] += min(delay, Double(hours * 3600) - session.activeTime)
            session.advance(by: delay)
            ticks += 1
            try expect(ticks < 1_000_000, "Long-duration run scheduled too many callbacks or stalled.")
            try expect((100...900).contains(player.x), "Pet left its stage.")
            if player.clipID != before {
                try expect(legalNext[before]?.contains(player.clipID) == true,
                           "Illegal phase: \(before) to \(player.clipID).")
                visited.insert(player.clipID)
                if ["stand-right", "stand-left", "lie-down", "seated-to-loaf", "loaf-to-sleep",
                    "sleep-to-loaf", "loaf-to-seated", "wake-up", "sit-right", "sit-left"].contains(player.clipID) {
                    transitionStarts += 1
                }
                if player.clipID == "walk-right" || player.clipID == "walk-left" { walks += 1 }
                if player.clipID == "yawn" { yawns += 1 }
                if player.clipID == "stretch" { stretches += 1 }
                if ["seated-idle", "loaf-idle", "sleeping-idle"].contains(player.clipID) {
                    let rest = player.clipID == "seated-idle" ? "seated" : player.clipID == "loaf-idle" ? "loaf" : "sleep"
                    restChain.append(rest)
                    if rest == "seated" { restChain.removeAll() }
                    else {
                        let alternating = restChain.reversed().prefix(while: { $0 != "seated" }).count
                        maxAlternatingChain = max(maxAlternatingChain, alternating)
                        if alternating == 3 { pingPong += 1 }
                    }
                }
                if player.clipID == "yawn" {
                    if let lastYawn {
                        try expect(session.activeTime - lastYawn >= 239.999,
                                   "The autonomous yawn cooldown was bypassed.")
                    }
                    lastYawn = session.activeTime
                }
                events.append("\(session.activeTime):\(player.clipID):\(player.x)")
            }
        }
        try expect(visited.isSuperset(of: ["seated-idle", "loaf-idle", "sleeping-idle", "walk-right"]),
                   "Expected seated, loaf, sleep, and walk coverage over 24 hours.")
        try expect(maxAlternatingChain <= 3, "Alternating sleep/loaf chain exceeded the configured window.")
        let total = Double(hours * 3600)
        let motion = (occupied["movement"]! + occupied["other"]!) / total * 100
        let inFlight = !player.isSeated && !player.isLoafing && !player.isSleeping
        print(String(format: "SIM %@ seed=%llu seated=%.2f%% loaf=%.2f%% sleep=%.2f%% motion=%.2f%% transitions/h=%.2f walks/h=%.2f yawns/h=%.2f stretches/h=%.2f alternating=%d maxChain=%d inFlight=%d",
                     level.rawValue, seed, occupied["seated"]! / total * 100,
                     occupied["loaf"]! / total * 100, occupied["sleep"]! / total * 100,
                     motion, Double(transitionStarts) / Double(hours),
                     Double(walks) / Double(hours), Double(yawns) / Double(hours),
                     Double(stretches) / Double(hours), pingPong, maxAlternatingChain, inFlight ? 1 : 0))
        return events
    }
}
