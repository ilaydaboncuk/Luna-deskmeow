import CoreGraphics
import Foundation

enum Direction: String, CaseIterable {
    case left, right

    var sign: CGFloat { self == .left ? -1 : 1 }
}

enum Activity: Equatable {
    case seated, loaf, walk(Direction), sleep, stretch, yawn, pet
}

final class PetPlayer {
    private enum Phase: Equatable {
        case seated, stand(Direction), walk(Direction), sit(Direction)
        case seatedToLoaf, loaf, loafToSeated, loafToSleep, sleepingToLoaf
        case lieDown, sleeping, wakeUp, stretch, yawn, pet

        var clipID: String {
            switch self {
            case .seated: "seated-idle"
            case .seatedToLoaf: "seated-to-loaf"
            case .loaf: "loaf-idle"
            case .loafToSeated: "loaf-to-seated"
            case .loafToSleep: "loaf-to-sleep"
            case .sleepingToLoaf: "sleep-to-loaf"
            case .stand(let direction): "stand-\(direction.rawValue)"
            case .walk(let direction): "walk-\(direction.rawValue)"
            case .sit(let direction): "sit-\(direction.rawValue)"
            case .lieDown: "lie-down"
            case .sleeping: "sleeping-idle"
            case .wakeUp: "wake-up"
            case .stretch: "stretch"
            case .yawn: "yawn"
            case .pet: "pet-reaction"
            }
        }

        static let core: [Self] = [.seated] + Direction.allCases.map(Self.walk)
        static let walkTransitions: [Self] = Direction.allCases.flatMap { [.stand($0), .sit($0)] }
        static let sleepGroup: [Self] = [.sleeping, .lieDown, .wakeUp]
        static let loafGroup: [Self] = [.loaf, .seatedToLoaf, .loafToSeated]
        static let sleepLoafGroup: [Self] = [.loafToSleep, .sleepingToLoaf]
        static let loopIDs = Set((core + [.sleeping, .loaf]).map(\.clipID))
    }

    struct Capabilities {
        let walkTransitions: Bool
        let sleep: Bool
        let loaf: Bool
        let sleepLoaf: Bool
        let stretch: Bool
        let yawn: Bool
        var pet = false
    }

    private struct InvalidClips: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private let library: SpriteLibrary
    let capabilities: Capabilities
    private let demoActivities: [Activity]
    private let walkSpeed: CGFloat
    private var random: PetRandom
    private var phase = Phase.seated
    private var elapsed: TimeInterval = 0
    private var blinkCycle: [(index: Int, end: TimeInterval)] = []
    private var walkCycles = 0
    private var demoIndex: Int?
    private var walkDestination: CGFloat?

    private(set) var activity: Activity = .seated
    private(set) var facing: Direction = .right
    private(set) var x: CGFloat = 0
    private(set) var horizontalRange: ClosedRange<CGFloat> = 0...0
    private var pointsPerPixel: CGFloat = 1

    init(library: SpriteLibrary, walkSpeed: CGFloat = 180,
         seed: UInt64 = .random(in: .min ... .max)) throws {
        self.library = library
        self.walkSpeed = walkSpeed
        random = PetRandom(seed: seed)
        let ids = Set(library.clips.keys)
        let missing = Phase.core.map(\.clipID).filter { !ids.contains($0) }
        guard missing.isEmpty else {
            throw InvalidClips(reason: "Runtime missing required clips: \(missing.joined(separator: ", ")).")
        }
        func includesGroup(_ phases: [Phase]) throws -> Bool {
            let group = Set(phases.map(\.clipID))
            if group.isDisjoint(with: ids) { return false }
            guard group.isSubset(of: ids) else {
                throw InvalidClips(reason: "Supply all clips in the group: \(group.sorted().joined(separator: ", ")).")
            }
            return true
        }
        let sleep = try includesGroup(Phase.sleepGroup)
        let loaf = try includesGroup(Phase.loafGroup)
        let sleepLoaf = try includesGroup(Phase.sleepLoafGroup)
        guard !sleepLoaf || (sleep && loaf) else {
            throw InvalidClips(reason: "Sleep/loaf transitions require both sleep and loaf support.")
        }
        for (id, clip) in library.clips {
            let expected: SpriteClip.Playback = Phase.loopIDs.contains(id) ? .loop : .once
            guard clip.playback == expected else {
                throw InvalidClips(reason: "\(id) playback must be \(expected.rawValue).")
            }
        }
        let stretch = ids.contains(Phase.stretch.clipID)
        let yawn = ids.contains(Phase.yawn.clipID)
        capabilities = try Capabilities(walkTransitions: includesGroup(Phase.walkTransitions),
                                        sleep: sleep, loaf: loaf, sleepLoaf: sleepLoaf,
                                        stretch: stretch, yawn: yawn,
                                        pet: ids.contains(Phase.pet.clipID))

        var demo: [Activity] = [.walk(.right), .walk(.left)]
        if loaf { demo.insert(.loaf, at: 0) }
        if sleep { demo.append(.sleep) }
        if sleepLoaf { demo += [.loaf, .sleep] }
        if stretch { demo.append(.stretch) }
        if yawn { demo.append(.yawn) }
        demoActivities = demo + [.seated]
        resetBlink()
    }

    var isDemo: Bool { demoIndex != nil }
    var isSeated: Bool { phase == .seated && activity == .seated }
    var isLoafing: Bool { phase == .loaf && activity == .loaf }
    var isSleeping: Bool { phase == .sleeping && activity == .sleep }
    var isResting: Bool { phase == .sleeping || phase == .lieDown || phase == .loaf }
    var isWalking: Bool {
        if case .walk = phase { return true }
        if case .stand = phase { return true }
        return false
    }
    var clipID: String { phase.clipID }
    private var clip: SpriteClip { library.clips[clipID]! }

    var frameIndex: Int {
        if phase == .seated, let blink = blinkCycle.first(where: { elapsed < $0.end }) {
            return blink.index
        }
        return clip.frameIndex(at: elapsed)
    }

    var image: CGImage { clip.frames[frameIndex].image }

    var timeToCycleEnd: TimeInterval { cycleDuration - elapsed }

    var nextUpdate: TimeInterval {
        let boundary: TimeInterval
        if phase == .seated, let blink = blinkCycle.first(where: { elapsed < $0.end }) {
            boundary = blink.end - elapsed
        } else {
            boundary = clip.timeToNextFrame(at: elapsed)
        }
        if case .walk = phase { return min(boundary, timeToCycleEnd, 1.0 / 30) }
        return min(boundary, timeToCycleEnd)
    }

    func walkStride(_ direction: Direction) -> CGFloat {
        walkSpeed * pointsPerPixel * library.clips[Phase.walk(direction).clipID]!.duration
    }

    func setStage(range: ClosedRange<CGFloat>, scale: CGFloat, initialX: CGFloat? = nil) {
        horizontalRange = range
        pointsPerPixel = scale
        x = min(max(initialX ?? x, range.lowerBound), range.upperBound)
        if let destination = walkDestination {
            walkDestination = min(max(destination, range.lowerBound), range.upperBound)
        }
    }

    func supports(_ activity: Activity) -> Bool {
        switch activity {
        case .seated, .walk: true
        case .sleep: capabilities.sleep
        case .loaf: capabilities.loaf
        case .stretch: capabilities.stretch
        case .yawn: capabilities.yawn
        case .pet: capabilities.pet
        }
    }

    func select(_ activity: Activity, destination: CGFloat? = nil, routeNow: Bool = true) {
        guard supports(activity) else { return }
        demoIndex = nil
        self.activity = activity
        walkDestination = destination
        if routeNow { routeFromRest() }
    }

    func toggleDemo(routeNow: Bool = true) {
        if isDemo {
            select(.seated, routeNow: routeNow)
        } else {
            demoIndex = 0
            walkDestination = nil
            activity = demoActivities[0]
            if routeNow { routeFromRest() }
        }
    }

    func applyPendingActivity() {
        routeFromRest()
    }

    func advance(by delta: TimeInterval) {
        var remaining = delta
        while remaining > 0 {
            routeFromRest()
            let end = cycleDuration
            let step = min(remaining, end - elapsed)
            if case .walk(let direction) = phase {
                let edge = direction == .left ? horizontalRange.lowerBound : horizontalRange.upperBound
                let limit = walkDestination ?? edge
                let distance = max(0, (limit - x) * direction.sign)
                let travel = walkSpeed * pointsPerPixel * step
                x = min(max(x + direction.sign * min(distance, travel),
                            horizontalRange.lowerBound), horizontalRange.upperBound)
                if distance <= travel + 0.000_001, activity == .walk(direction) {
                    finishWalkRequest()
                }
            }
            remaining -= step
            if step >= end - elapsed {
                finishCycle()
            } else {
                elapsed += step
            }
        }
    }

    private var cycleDuration: TimeInterval {
        if phase == .seated {
            if isDemo, activity == .seated { return 2 }
            return blinkCycle.last?.end ?? clip.duration
        }
        return clip.duration
    }

    private func routeFromRest() {
        if phase == .loaf, elapsed > 0 { return } // Leave only at the approved breathing-loop boundary.
        if phase == .seated, let neutralHold = blinkCycle.first, elapsed >= neutralHold.end {
            return // Complete the blink before leaving the neutral seated pose.
        }
        if case .walk(let direction) = phase, elapsed == 0, activity != .walk(direction) {
            finishWalking(direction)
        }
        switch (phase, activity) {
        case (.seated, .walk(let direction)):
            enter(capabilities.walkTransitions ? .stand(direction) : .walk(direction))
        case (.seated, .sleep): enter(.lieDown)
        case (.seated, .loaf): enter(.seatedToLoaf)
        case (.loaf, .sleep) where capabilities.sleepLoaf: enter(.loafToSleep)
        case (.loaf, let activity) where activity != .loaf: enter(.loafToSeated)
        case (.sleeping, .loaf) where capabilities.sleepLoaf: enter(.sleepingToLoaf)
        case (.seated, .stretch): enter(.stretch)
        case (.seated, .yawn): enter(.yawn)
        case (.seated, .pet): enter(.pet)
        case (.sleeping, let activity) where activity != .sleep: enter(.wakeUp)
        default: break
        }
    }

    private func finishCycle() {
        switch phase {
        case .seated:
            if isDemo, activity == .seated {
                nextDemoActivity()
            } else {
                resetBlink()
            }
        case .stand(let direction):
            enter(activity == .walk(direction) ? .walk(direction) : .sit(direction))
        case .walk(let direction):
            walkCycles += 1
            if isDemo, walkCycles >= 5, activity == .walk(direction) { finishWalkRequest() }
            if activity != .walk(direction) { finishWalking(direction) }
        case .sit, .wakeUp, .loafToSeated:
            enter(.seated)
        case .lieDown:
            enter(.sleeping)
        case .seatedToLoaf, .sleepingToLoaf:
            enter(.loaf)
        case .loafToSleep:
            enter(.sleeping)
        case .loaf:
            if isDemo, activity == .loaf { nextDemoActivity() }
        case .sleeping:
            if isDemo, activity == .sleep { nextDemoActivity() }
        case .stretch:
            finishExpression(.stretch)
        case .yawn:
            finishExpression(.yawn)
        case .pet:
            finishExpression(.pet)
        }
        elapsed = 0
        routeFromRest()
    }

    /// Puts the pet straight into a calm seated pose, e.g. after being carried or landing.
    func settle() {
        demoIndex = nil
        walkDestination = nil
        activity = .seated
        enter(.seated)
    }

    /// Starts the session asleep when the character has a sleep set.
    func startSleeping() {
        guard capabilities.sleep else { return }
        demoIndex = nil
        walkDestination = nil
        activity = .sleep
        enter(.sleeping)
    }

    /// Moves the pet together with the surface it stands on.
    func shift(by delta: CGFloat) {
        x += delta
        if let destination = walkDestination { walkDestination = destination + delta }
    }

    private func enter(_ phase: Phase) {
        self.phase = phase
        switch phase {
        case .walk(let direction), .stand(let direction), .sit(let direction): facing = direction
        default: break
        }
        elapsed = 0
        walkCycles = 0
        if phase == .seated { resetBlink() }
    }

    private func finishWalking(_ direction: Direction) {
        enter(capabilities.walkTransitions ? .sit(direction) : .seated)
    }

    private func finishWalkRequest() {
        if isDemo {
            nextDemoActivity()
        } else {
            activity = .seated
        }
    }

    private func finishExpression(_ expression: Activity) {
        if activity == expression {
            if isDemo {
                nextDemoActivity()
            } else {
                activity = .seated
            }
        }
        enter(.seated)
    }

    private func nextDemoActivity() {
        guard let demoIndex else { return }
        let next = (demoIndex + 1) % demoActivities.count
        self.demoIndex = next
        activity = demoActivities[next]
    }

    private func resetBlink() {
        guard let idle = library.seatedIdle else { return }
        var end = TimeInterval.random(in: idle.interval, using: &random)
        blinkCycle = [(idle.neutral, end)]
        for index in idle.blink {
            end += clip.frames[index].duration
            blinkCycle.append((index, end))
        }
    }
}
