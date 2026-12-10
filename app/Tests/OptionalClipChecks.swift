import AppKit

extension PrototypeChecks {
    static func checkOptionalClips() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.fill(CGRect(x: 1, y: 1, width: 2, height: 2))
        let sheet = NSBitmapImageRep(cgImage: context.makeImage()!)
        try sheet.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("fixture.png"))

        let core = ["seated-idle", "walk-right", "walk-left"]
        let sleep = ["sleeping-idle", "lie-down", "wake-up"]
        let loaf = ["loaf-idle", "seated-to-loaf", "loaf-to-seated"]
        let loops = Set(core + ["sleeping-idle", "loaf-idle"])
        func load(_ extra: [String] = []) throws -> PetPlayer {
            let frames: [[String: Any]] = [400, 600].map {
                ["rect": [0, 0, 4, 4], "duration_ms": $0]
            }
            let clips: [String: [String: Any]] = Dictionary(uniqueKeysWithValues: (core + extra).map {
                ($0, ["path": "fixture.png", "playback": loops.contains($0) ? "loop" : "once", "frames": frames])
            })
            let metadata: [String: Any] = ["canvas_size": [4, 4], "anchor": [2, 3], "animations": clips]
            let runtime = directory.appendingPathComponent("runtime.json")
            try JSONSerialization.data(withJSONObject: metadata).write(to: runtime)
            let player = try PetPlayer(library: SpriteLibrary(metadataURL: runtime), walkSpeed: 10, seed: 19)
            player.setStage(range: 0...100, scale: 1, initialX: 50)
            return player
        }
        let profile = BehaviorProfile(seatedSeconds: 1...1, sleepSeconds: 1...1, loafSeconds: 1...1,
            stretchAfterWakeChance: 1, yawnCooldownSeconds: 10, walkCycles: 1...1,
            walkSourcePixelsPerSecond: 10, walkWeight: 1, sleepWeight: 100,
            seatedNextWalkWeight: nil, seatedNextLoafWeight: 100, seatedNextSleepWeight: nil,
            loafNextSeatedWeight: 0, loafNextSleepWeight: 100,
            sleepNextSeatedWeight: 0, sleepNextLoafWeight: 100,
            sleepLoafRepeatWindow: nil, activityLevelMultipliers: nil, yawnWeight: 100)
        func scheduler(_ player: PetPlayer) -> BehaviorScheduler {
            BehaviorScheduler(profile: profile, capabilities: player.capabilities, seed: 21)
        }

        let player = try load()
        let session = PetSession(player: player, scheduler: scheduler(player), autonomous: false)
        session.paused = true
        session.select(.walk(.right))
        for activity: Activity in [.sleep, .loaf, .stretch, .yawn] { session.select(activity) }
        session.advance(by: 100)
        try expect(session.manualActivity == .walk(.right)
                   && player.clipID == "seated-idle" && player.x == 50
                   && session.activeTime == 0 && session.nextUpdate == nil,
                   "An unavailable override must leave a paused supported request pending.")
        session.paused = false
        try expect(player.clipID == "walk-right", "Resume directly into the core-only walk.")
        session.select(.walk(.left))
        session.advance(by: 0.5)
        try expect(player.clipID == "walk-left" && player.x == 45,
                   "Reverse immediately at a walk cycle boundary without stand/sit clips.")
        player.setStage(range: 42...90, scale: 1)
        session.advance(by: 1)
        try expect(player.isSeated && player.x == 42, "Stop at the new stage limit and sit directly.")
        player.setStage(range: 0...200, scale: 1, initialX: 100)
        session.toggleDemo()
        player.select(.sleep)
        try expect(player.isDemo, "An unavailable direct request must leave demo active.")
        var visited: Set<String> = []
        var shortSeatedUpdates = 0
        for _ in 0..<600 {
            visited.insert(player.clipID)
            let delay = session.nextUpdate ?? 0
            if player.clipID == "seated-idle", delay < 0.001 {
                shortSeatedUpdates += 1
            } else {
                shortSeatedUpdates = 0
            }
            try expect(shortSeatedUpdates < 2, "Demo must schedule looped seated frames without polling.")
            session.advance(by: max(delay, 0.001))
            try expect(player.horizontalRange.contains(player.x), "Core-only demo left its bounds.")
        }
        try expect(visited == Set(core), "Core-only demo must play exactly the available clips.")

        var coreScheduler = scheduler(player)
        if case .walk = coreScheduler.choose(at: 0, x: 50, range: 0...100, rightStride: 10, leftStride: 10) {
            // The sole available positive weight is the walk.
        } else { try expect(false, "Filter out all unavailable seated choices before drawing.") }
        try expect(coreScheduler.choose(at: 1, x: 0, range: 0...1, rightStride: 10, leftStride: 10) == nil,
                   "Zero eligible weights should yield a new seated wait.")
        try expect(!coreScheduler.shouldStretchAfterWake(), "Skip the unavailable wake stretch.")

        let loafOnly = try load(loaf)
        loafOnly.select(.loaf)
        loafOnly.advance(by: 1)
        try expect(loafOnly.isLoafing, "Loaf can run independently of sleep.")
        let paired = try load(sleep + loaf)
        paired.select(.loaf)
        paired.advance(by: 1)
        paired.select(.sleep)
        try expect(paired.clipID == "loaf-to-seated", "Use the seated route from loaf to sleep.")
        paired.advance(by: 1)
        try expect(paired.clipID == "lie-down", "Continue from seated toward sleep.")
        paired.advance(by: 1)
        paired.select(.loaf)
        try expect(paired.clipID == "wake-up", "Use the seated route from sleep to loaf.")
        paired.advance(by: 1)
        try expect(paired.clipID == "seated-to-loaf", "Continue from seated toward loaf.")
        var pairedScheduler = scheduler(paired)
        for state in ["loaf", "sleep"] {
            try expect(pairedScheduler.choose(at: 0, state: state, x: 50, range: 0...100,
                                              rightStride: 10, leftStride: 10) == nil,
                       "Direct rest weights require both direct transitions.")
        }

        let yawning = try load(["yawn"])
        var yawnScheduler = scheduler(yawning)
        func chooseYawn(at time: Double) -> BehaviorScheduler.Action? {
            yawnScheduler.choose(at: time, x: 0, range: 0...0, rightStride: 10, leftStride: 10)
        }
        try expect(chooseYawn(at: 0) == .yawn && chooseYawn(at: 9) == nil && chooseYawn(at: 10) == .yawn,
                   "Yawn should work without sleep or stretch and retain its cooldown.")
        let stretchOnly = try load(["stretch"])
        try expect(stretchOnly.supports(.stretch) && !stretchOnly.supports(.yawn),
                   "Stretch must be recognized independently of yawn.")
        stretchOnly.select(.stretch)
        try expect(stretchOnly.clipID == "stretch", "A seated manual stretch needs no sleep clip.")

        for extra in [sleep, sleep + ["stretch"]] {
            let waking = try load(extra)
            let wakingSession = PetSession(player: waking, scheduler: scheduler(waking))
            wakingSession.advance(by: 0.99)
            try expect(waking.isSeated, "Stretch must not trigger from ordinary seated idle.")
            waking.setStage(range: 50...50, scale: 1)
            wakingSession.advance(by: 0.02)
            try expect(waking.clipID == "lie-down", "Sleep is the only eligible action on a narrow stage.")
            wakingSession.advance(by: 3)
            try expect(waking.isSeated, "Autonomous wake passes through seated.")
            wakingSession.advance(by: 2)
            try expect((waking.clipID == "stretch") == extra.contains("stretch"),
                       "Only an available stretch triggers after a wake and settle.")
        }
        print("PASS: core-only demo, bounds, pauses and overrides, independent clips, seated fallbacks, and filtered scheduling")
    }
}
