import Foundation

final class PetSession {
    private static let manualIdleHold: TimeInterval = 90
    private static let wakeSettle: TimeInterval = 2

    let player: PetPlayer
    private var scheduler: BehaviorScheduler
    private var wait: TimeInterval?
    private var stretchAfterWake = false
    private(set) var activeTime: TimeInterval = 0
    private(set) var manualActivity: Activity?
    private(set) var autonomous: Bool
    private(set) var level: ActivityLevel
    var paused = false { didSet { resumeIfVisible() } }
    /// Being dragged or in the air: playback and decisions stop.
    var carried = false { didSet { resumeIfVisible() } }
    /// An outside plan (such as walking to a jump spot) is running: autonomy waits.
    var holding = false
    var hidden = false { didSet { resumeIfVisible() } }

    init(player: PetPlayer, scheduler: BehaviorScheduler,
         autonomous: Bool = true, level: ActivityLevel = .normal) {
        self.player = player
        self.scheduler = scheduler
        self.autonomous = autonomous
        self.level = level
        reconcile()
    }

    var isSuspended: Bool { paused || hidden || carried }
    var nextUpdate: TimeInterval? {
        isSuspended ? nil : min(player.nextUpdate, wait ?? .infinity)
    }

    func select(_ activity: Activity) {
        guard player.supports(activity) else { return }
        clearWait()
        manualActivity = activity
        if activity == .yawn { scheduler.recordYawn(at: activeTime) }
        player.select(activity, routeNow: !isSuspended)
        reconcile()
    }

    func toggleDemo() {
        clearWait()
        manualActivity = nil
        player.toggleDemo(routeNow: !isSuspended)
        reconcile()
    }

    func setAutonomous(_ enabled: Bool) {
        autonomous = enabled
        clearWait()
        manualActivity = nil
        player.select(.seated, routeNow: !isSuspended)
        reconcile()
    }

    func setLevel(_ level: ActivityLevel) {
        self.level = level
        if autonomous, !player.isDemo, manualActivity == nil, player.isSeated, !stretchAfterWake {
            wait = scheduler.seatedDelay(level: level)
        }
    }

    func advance(by delta: TimeInterval) {
        guard !isSuspended else { return }
        var remaining = delta
        while remaining > 0 {
            // Notice phase boundaries even when a simulated step spans several clips.
            let step = min(remaining, player.timeToCycleEnd, wait ?? .infinity)
            player.advance(by: step)
            activeTime += step
            remaining -= step
            if let wait { self.wait = wait - step }
            reconcile()
        }
    }

    private func clearWait() {
        wait = nil
        stretchAfterWake = false
    }

    private func resumeIfVisible() {
        guard !isSuspended else { return }
        player.applyPendingActivity()
        reconcile()
    }

    private func reconcile() {
        guard !isSuspended, !holding, autonomous, !player.isDemo else { return }

        if let manualActivity {
            switch manualActivity {
            case .seated where player.isSeated, .sleep where player.isSleeping:
                if wait == nil { wait = Self.manualIdleHold }
                guard wait == 0 else { return }
                player.select(.seated)
            case .loaf where player.isLoafing:
                if wait == nil { wait = Self.manualIdleHold }
                guard wait == 0 else { return }
                player.select(.seated)
            case .walk, .yawn, .stretch, .pet:
                guard player.isSeated else { return }
            default: return
            }
            self.manualActivity = nil
            wait = nil
        }

        if player.isSleeping {
            if wait == nil {
                // Wake on the neutral boundary of a breathing cycle.
                let cycle = player.timeToCycleEnd
                let limit = floor(scheduler.profile.sleepSeconds.upperBound / cycle)
                let cycles = max(1, min(limit, ceil(scheduler.sleepDelay(level: level) / cycle)))
                wait = cycles * cycle
            }
            if wait == 0 {
                wait = nil
                switch scheduler.choose(at: activeTime, state: "sleep", x: player.x,
                                        range: player.horizontalRange,
                                        rightStride: player.walkStride(.right), leftStride: player.walkStride(.left)) {
                case .loaf:
                    scheduler.recordRest("sleep")
                    player.select(.loaf)
                default:
                    scheduler.recordRest("sleep")
                    stretchAfterWake = scheduler.shouldStretchAfterWake()
                    player.select(.seated)
                }
            }
            return
        }

        if player.isLoafing {
            if wait == nil { wait = scheduler.loafDelay(level: level) }
            guard wait == 0 else { return }
            wait = nil
            scheduler.recordRest("loaf")
            switch scheduler.choose(at: activeTime, state: "loaf", x: player.x, range: player.horizontalRange,
                                    rightStride: player.walkStride(.right), leftStride: player.walkStride(.left)) {
            case .sleep: player.select(.sleep)
            default: player.select(.seated)
            }
            return
        }

        guard player.isSeated else { return }
        if wait == nil {
            wait = stretchAfterWake ? Self.wakeSettle : scheduler.seatedDelay(level: level)
        }
        guard wait == 0 else { return }

        wait = nil
        if stretchAfterWake {
            stretchAfterWake = false
            player.select(.stretch)
            return
        }

        switch scheduler.choose(at: activeTime, state: "seated", x: player.x, range: player.horizontalRange,
                                rightStride: player.walkStride(.right), leftStride: player.walkStride(.left)) {
        case .walk(let direction, let destination):
            player.select(.walk(direction), destination: destination)
        case .sleep: scheduler.recordRest("seated"); player.select(.sleep)
        case .loaf: scheduler.recordRest("seated"); player.select(.loaf)
        case .seated: player.select(.seated)
        case .yawn: player.select(.yawn)
        case nil: wait = scheduler.seatedDelay(level: level)
        }
    }
}

enum PlaybackClock {
    static func elapsed(since previous: TimeInterval, now: TimeInterval,
                        scheduledDelay: TimeInterval) -> TimeInterval {
        let elapsed = now - previous
        // A late timer after suspension must never replay missed frames or travel.
        return (0...(scheduledDelay + 0.5)).contains(elapsed) ? elapsed : 0
    }
}
