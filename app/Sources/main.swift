import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, PetOverlayDelegate {
    private struct PendingJump { let x: CGFloat; let window: DesktopWindow }

    private let library: SpriteLibrary
    private let session: PetSession
    private let preferences: PetPreferences
    private var overlay: PetOverlay?
    private var layout: OverlayLayout?
    private var timer: Timer?
    private var scheduledDelay: TimeInterval = 0
    private var previousTick: TimeInterval = 0
    private var lastLayoutCheck: TimeInterval = 0
    private var systemSleeping = false
    private var sleepObservers: [NSObjectProtocol] = []
    private var statusItem: NSStatusItem?
    private var animationItems: [(NSMenuItem, Activity)] = []
    private var sizeItems: [NSMenuItem] = []
    private var activityItems: [(NSMenuItem, ActivityLevel)] = []
    private var groundItems: [NSMenuItem] = []
    private var groundMenu: NSMenuItem?
    private var autonomousItem: NSMenuItem?
    private var pauseItem: NSMenuItem?
    private var visibilityItem: NSMenuItem?
    private var demoItem: NSMenuItem?

    // Interaction: surfaces, jumps, falls and carrying.
    private let explore: Bool
    private let petName: String
    private var surface = Surface.floor
    private var perchedWindow: DesktopWindow?
    private var coveredSince: TimeInterval?
    private var pendingInitialX: CGFloat?
    private var flight: Flight?
    private var flightTimer: Timer?
    private var pollTimer: Timer?
    private var lastPerchCheck: TimeInterval = 0
    private var lastExploreCheck: TimeInterval = 0
    private var nextExplore: TimeInterval = ProcessInfo.processInfo.systemUptime + 20
    private var pendingJump: PendingJump?

    // Extra cat behaviors.
    private var performance: Performance?
    private var performanceTimer: Timer?
    private var nextIdleTrick: TimeInterval = ProcessInfo.processInfo.systemUptime + 45
    private var lastMouse = CGPoint.zero
    private var mouseStillSince: TimeInterval = 0
    private var hoverSince: TimeInterval?
    private var strokeDistance: CGFloat = 0
    private var strokeWindowStart: TimeInterval = 0
    private var strokes: [TimeInterval] = []
    private var trickCooldown: TimeInterval = 0
    private var chaseCooldown: TimeInterval = 0
    private var typingSince: TimeInterval?
    private var attentionCooldown: TimeInterval = ProcessInfo.processInfo.systemUptime + 60
    private var attentionAfterLanding = false
    private var attentionWalkTarget: CGFloat?

    init(library: SpriteLibrary, session: PetSession, preferences: PetPreferences, explore: Bool = false,
         name: String = "DeskLoaf") {
        self.library = library
        self.session = session
        self.preferences = preferences
        self.explore = explore
        self.petName = name
        session.hidden = preferences.hidden
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        updateLayout()
        schedule()
        let poll = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll
        let center = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil,
                               queue: .main) { [weak self] _ in
                self?.systemSleeping = true
                self?.schedule()
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                               queue: .main) { [weak self] _ in
                self?.systemSleeping = false
                self?.applicationDidChangeScreenParameters(
                    Notification(name: NSApplication.didChangeScreenParametersNotification))
            }
        ]
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        pollTimer?.invalidate()
        flightTimer?.invalidate()
        sleepObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        updateLayout()
        schedule()
    }

    private func updateLayout() {
        lastLayoutCheck = ProcessInfo.processInfo.systemUptime
        guard let screen = NSScreen.screens.first else {
            layout = nil
            overlay?.orderOut(nil)
            return
        }
        let stage = stageFrame(on: screen)
        let layout = OverlayLayout(library: library, height: CGFloat(preferences.height),
                                   visibleFrame: stage.frame, backingScale: screen.backingScaleFactor,
                                   groundOffset: stage.offset)
        guard self.layout != layout || pendingInitialX != nil else { return }
        self.layout = layout
        session.player.setStage(range: layout.horizontalRange, scale: layout.scale,
                                initialX: overlay == nil ? screen.visibleFrame.midX : pendingInitialX)
        pendingInitialX = nil
        if overlay == nil {
            let created = PetOverlay()
            created.interactionDelegate = self
            overlay = created
        }
        present()
    }

    private func floorLayout(on screen: NSScreen) -> OverlayLayout {
        OverlayLayout(library: library, height: CGFloat(preferences.height),
                      visibleFrame: screen.visibleFrame, backingScale: screen.backingScaleFactor,
                      groundOffset: CGFloat(preferences.groundOffset))
    }

    /// The strip the pet walks on: the bottom of the screen, or the top edge of a window.
    private func stageFrame(on screen: NSScreen) -> (frame: CGRect, offset: CGFloat) {
        let visible = screen.visibleFrame
        if case .window = surface, let window = perchedWindow {
            let left = max(window.frame.minX, visible.minX)
            let right = min(window.frame.maxX, visible.maxX)
            if right - left > 40 {
                return (CGRect(x: left, y: window.frame.maxY, width: right - left,
                               height: max(1, visible.maxY - window.frame.maxY)), -1)
            }
        }
        surface = .floor
        perchedWindow = nil
        return (visible, CGFloat(preferences.groundOffset))
    }

    private func present() {
        if flight != nil || performance != nil || overlay?.isDragging == true { return }
        guard let layout, let overlay, !session.hidden else {
            overlay?.orderOut(nil)
            return
        }
        overlay.present(session.player, layout: layout)
        if !overlay.isVisible { overlay.orderFrontRegardless() }
    }

    private func advancePlayback() {
        guard timer != nil, !systemSleeping, layout != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        session.advance(by: PlaybackClock.elapsed(since: previousTick, now: now,
                                                   scheduledDelay: scheduledDelay))
        previousTick = now
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard layout != nil, !systemSleeping, let next = session.nextUpdate else { return }
        let delay = max(next, 0.001)
        previousTick = ProcessInfo.processInfo.systemUptime
        scheduledDelay = delay
        let update = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            // Dock geometry can change independently of display configuration.
            // Check it on an existing playback wakeup.
            if ProcessInfo.processInfo.systemUptime - lastLayoutCheck >= 1 {
                updateLayout()
            }
            advancePlayback()
            present()
            schedule()
        }
        update.tolerance = min(delay * 0.1, 0.025)
        timer = update
        RunLoop.main.add(update, forMode: .common)
    }

    private func change(_ action: () -> Void) {
        advancePlayback()
        action()
        updateLayout()
        present()
        schedule()
    }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = petName
        let menu = NSMenu()
        menu.delegate = self

        let automatic = makeItem("Autonomous Mode", #selector(toggleAutonomous))
        autonomousItem = automatic
        menu.addItem(automatic)
        let pause = makeItem("Pause", #selector(togglePause))
        pauseItem = pause
        menu.addItem(pause)
        let visibility = makeItem("Hide Pet", #selector(toggleVisibility))
        visibilityItem = visibility
        menu.addItem(visibility)
        menu.addItem(.separator())

        let animations = addSubmenu("Animation", to: menu)
        let choices: [(String, Activity)] = [
            ("Seated Idle", .seated), ("Loaf", .loaf), ("Walk Left", .walk(.left)), ("Walk Right", .walk(.right)),
            ("Sleep", .sleep), ("Stretch", .stretch), ("Yawn", .yawn), ("Pet", .pet)
        ]
        for (title, activity) in choices where session.player.supports(activity) {
            let animation = makeItem(title, #selector(selectAnimation(_:)), tag: animationItems.count)
            animationItems.append((animation, activity))
            animations.addItem(animation)
        }

        let tricks = addSubmenu("Tricks", to: menu)
        for (index, title) in ["Groom", "Knead", "Slow Blink", "Cheek Rub", "Belly Up"].enumerated() {
            tricks.addItem(makeItem(title, #selector(selectTrick(_:)), tag: index))
        }

        let demo = makeItem("Demo Mode", #selector(toggleDemo))
        demoItem = demo
        menu.addItem(demo)

        let levels = addSubmenu("Activity Level", to: menu)
        for level in ActivityLevel.allCases {
            let item = makeItem(level.rawValue.capitalized, #selector(selectLevel(_:)),
                                tag: activityItems.count)
            activityItems.append((item, level))
            levels.addItem(item)
        }

        let sizes = addSubmenu("Character Height", to: menu)
        for points in PetPreferences.sizes {
            let size = makeItem("\(points) pt", #selector(selectSize(_:)), tag: points)
            sizeItems.append(size)
            sizes.addItem(size)
        }

        let ground = addSubmenu("Ground Offset", to: menu)
        groundMenu = menu.items.last
        for (title, adjustment) in [("Raise by 1 pt", 1), ("Lower by 1 pt", -1), ("Reset to default", 0)] {
            let item = makeItem(title, #selector(adjustGround(_:)), tag: adjustment)
            groundItems.append(item)
            ground.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(makeItem("Quit \(petName)", #selector(quit), key: "q"))
        item.menu = menu
        statusItem = item
    }

    private func addSubmenu(_ title: String, to menu: NSMenu) -> NSMenu {
        let submenu = NSMenu()
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
        return submenu
    }

    private func makeItem(_ title: String, _ action: Selector, tag: Int = 0, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.tag = tag
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        for (item, activity) in animationItems {
            item.state = activity == session.manualActivity ? .on : .off
        }
        for item in sizeItems { item.state = item.tag == preferences.height ? .on : .off }
        for (item, level) in activityItems { item.state = level == session.level ? .on : .off }
        let offset = preferences.groundOffset
        groundMenu?.title = offset == 0 ? "Ground Offset" : "Ground Offset (\(offset > 0 ? "+" : "")\(offset) pt)"
        for item in groundItems {
            item.isEnabled = item.tag == 0 || PetPreferences.groundOffsets.contains(offset + item.tag)
        }
        groundMenu?.submenu?.autoenablesItems = false
        autonomousItem?.state = session.autonomous ? .on : .off
        pauseItem?.title = session.paused ? "Resume" : "Pause"
        visibilityItem?.title = session.hidden ? "Show Pet" : "Hide Pet"
        demoItem?.state = session.player.isDemo ? .on : .off
    }

    @objc private func selectAnimation(_ item: NSMenuItem) {
        change { session.select(animationItems[item.tag].1) }
    }

    @objc private func selectTrick(_ item: NSMenuItem) {
        guard flight == nil, performance == nil else { return }
        cancelPendingJump()
        if !session.player.isSeated { session.player.settle() }
        let facing = session.player.facing.rawValue
        switch item.tag {
        case 0: play([.init(clip: "groom", loops: 1)])
        case 1: play([.init(clip: "knead-\(facing)", loops: 4)])
        case 2: play([.init(clip: "slow-blink", loops: 1)])
        case 3: play([.init(clip: "cheek-rub", loops: 2)])
        default: _ = bellyUp()
        }
    }

    @objc private func selectSize(_ item: NSMenuItem) {
        change { preferences.height = item.tag }
    }

    @objc private func selectLevel(_ item: NSMenuItem) {
        change {
            let level = activityItems[item.tag].1
            preferences.level = level
            session.setLevel(level)
        }
    }

    @objc private func adjustGround(_ item: NSMenuItem) {
        change {
            preferences.groundOffset = item.tag == 0
                ? PetPreferences.defaultGroundOffset : preferences.groundOffset + item.tag
        }
    }

    @objc private func toggleAutonomous() {
        change {
            preferences.autonomous = !session.autonomous
            session.setAutonomous(preferences.autonomous)
        }
    }

    @objc private func togglePause() {
        change { session.paused.toggle() }
    }

    @objc private func toggleVisibility() {
        change {
            session.hidden.toggle()
            preferences.hidden = session.hidden
        }
    }

    @objc private func toggleDemo() {
        change { session.toggleDemo() }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Petting and carrying

    func overlayClicked() {
        guard flight == nil, !session.hidden else { return }
        cancelPendingJump()
        if performance != nil {
            stopPerformance()
            return
        }
        let player = session.player
        change {
            if player.isSleeping || player.isResting || player.isWalking {
                session.select(.seated)
            } else if player.isSeated, player.supports(.pet) {
                session.select(.pet)
            }
        }
    }

    func overlayDragBegan() {
        DebugLog.write("drag began")
        flightTimer?.invalidate()
        flightTimer = nil
        flight = nil
        cancelPendingJump()
        if performance != nil { stopPerformance(resume: false) }
        advancePlayback()
        session.carried = true
        schedule()
    }

    func overlayDragged(to origin: CGPoint) {
        guard let overlay else { return }
        overlay.show(image: heldImage(), frame: CGRect(origin: origin, size: overlay.frame.size))
    }

    func overlayDragEnded() {
        guard let overlay, let layout, let screen = NSScreen.screens.first else { return }
        let feet = CGPoint(x: overlay.frame.minX + layout.anchor.x, y: overlay.frame.minY + layout.anchor.y)
        let floor = floorLayout(on: screen)
        let x = min(max(feet.x, floor.horizontalRange.lowerBound), floor.horizontalRange.upperBound)
        var landing = Surface.floor
        var targetY = floor.groundY
        // She takes the visible window edge nearest to her paws. An edge a little above her
        // (she was let go over a window's body) is reached with a small hop; she never
        // drops through a window in front to the floor.
        let petHeight = CGFloat(preferences.height)
        let windows = WindowScanner.windows()
        var best = abs(feet.y - floor.groundY)
        for window in windows where window.frame.minX + 10 <= x && x <= window.frame.maxX - 10
            && window.frame.maxY <= feet.y + petHeight * 1.2
            && hasRoom(above: window, on: screen)
            && WindowScanner.topIsVisible(window, at: x, in: windows) {
            let distance = abs(feet.y - window.frame.maxY)
            if distance < best {
                best = distance
                landing = .window(window.id)
                targetY = window.frame.maxY - 1
            }
        }
        DebugLog.write("drop feet=(\(Int(x)), \(Int(feet.y))) floor=\(Int(floor.groundY)) "
            + "screenTop=\(Int(screen.visibleFrame.maxY)) result=\(landing)")
        for window in windows {
            let f = window.frame
            DebugLog.write("  window \(window.id) pid=\(window.pid) x=\(Int(f.minX))...\(Int(f.maxX)) "
                + "top=\(Int(f.maxY)) spanOK=\(f.minX + 10 <= x && x <= f.maxX - 10) "
                + "inReach=\(f.maxY <= feet.y + petHeight * 1.2) room=\(hasRoom(above: window, on: screen)) "
                + "visible=\(WindowScanner.topIsVisible(window, at: x, in: windows))")
        }
        let start = CGPoint(x: x, y: feet.y), end = CGPoint(x: x, y: targetY)
        let facing = session.player.facing
        begin(targetY > feet.y ? .jump(from: start, to: end, facing: facing, landing: landing, now: now)
                               : .fall(from: start, to: end, facing: facing, landing: landing, now: now))
    }

    /// A window counts as a ledge unless its top is pressed against the menu bar.
    private func hasRoom(above window: DesktopWindow, on screen: NSScreen) -> Bool {
        screen.visibleFrame.maxY - window.frame.maxY >= 24
    }

    private func heldImage() -> CGImage {
        if let held = library.clips["held"] {
            return held.frames[held.frameIndex(at: now.truncatingRemainder(dividingBy: held.duration))].image
        }
        return session.player.image
    }

    // MARK: - Jumps and falls

    private func begin(_ newFlight: Flight) {
        flightTimer?.invalidate()
        flight = newFlight
        pendingJump = nil
        session.holding = false
        session.carried = true
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.stepFlight() }
        RunLoop.main.add(timer, forMode: .common)
        flightTimer = timer
        stepFlight()
    }

    private func stepFlight() {
        guard let flight, let layout, let overlay else { return }
        let time = now
        overlay.show(image: flightImage(flight, at: time), frame: layout.frame(feet: flight.position(at: time)))
        if !overlay.isVisible, !session.hidden { overlay.orderFrontRegardless() }
        if flight.progress(at: time) >= 1 { land(flight) }
    }

    private func flightImage(_ flight: Flight, at time: TimeInterval) -> CGImage {
        let progress = flight.progress(at: time)
        if flight.kind == .jump, let jump = library.clips["jump-\(flight.facing.rawValue)"] {
            return jump.frames[min(jump.frames.count - 1, Int(progress * Double(jump.frames.count)))].image
        }
        if flight.kind == .fall, library.clips["held"] != nil { return heldImage() }
        let walk = library.clips["walk-\(flight.facing.rawValue)"]!
        return walk.frames[min(2, walk.frames.count - 1)].image
    }

    private func land(_ flight: Flight) {
        flightTimer?.invalidate()
        flightTimer = nil
        self.flight = nil
        surface = flight.landing
        perchedWindow = nil
        coveredSince = nil
        if case .window(let id) = flight.landing {
            perchedWindow = WindowScanner.windows().first { $0.id == id }
        }
        DebugLog.write("land on \(flight.landing) found=\(perchedWindow != nil) x=\(Int(flight.end.x))")
        pendingInitialX = flight.end.x
        session.player.settle()
        session.carried = false
        nextExplore = now + exploreDelay()
        updateLayout()
        present()
        schedule()
        if attentionAfterLanding {
            attentionAfterLanding = false
            play([.init(clip: "cheek-rub", loops: 2)])
        }
    }

    private func leaveWindow(jump: Bool) {
        guard let layout, let screen = NSScreen.screens.first else { return }
        if performance != nil { stopPerformance(resume: false) }
        let floor = floorLayout(on: screen)
        let player = session.player
        let start = CGPoint(x: player.x, y: layout.groundY)
        let reach = jump ? player.facing.sign * 90 : 0
        let x = min(max(player.x + reach, floor.horizontalRange.lowerBound), floor.horizontalRange.upperBound)
        let end = CGPoint(x: x, y: floor.groundY)
        advancePlayback()
        begin(jump ? .jump(from: start, to: end, facing: player.facing, landing: .floor, now: now)
                   : .fall(from: start, to: end, facing: player.facing, landing: .floor, now: now))
    }

    // MARK: - Watching the window she sits on, and exploring

    private func poll() {
        guard !session.hidden, !systemSleeping else { return }
        overlay?.updateMouseTransparency()
        let time = now
        if case .window = surface, time - lastPerchCheck >= 0.1 {
            lastPerchCheck = time
            checkPerch()
        }
        if time - lastExploreCheck >= 0.5 {
            lastExploreCheck = time
            exploreTick()
        }
        watchMouse(at: time)
    }

    // MARK: - Performances (extra clips)

    private func has(_ clip: String) -> Bool { library.clips[clip] != nil }

    /// Plays clips in place. Returns false when a clip is missing or she is busy.
    @discardableResult
    private func play(_ steps: [Performance.Step], then: Performance.Then = .none) -> Bool {
        guard flight == nil, performance == nil, overlay?.isDragging != true, !session.hidden,
              steps.allSatisfy({ has($0.clip) }) else { return false }
        advancePlayback()
        session.carried = true
        performance = Performance(steps: steps, stepStart: now, then: then)
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.stepPerformance() }
        RunLoop.main.add(timer, forMode: .common)
        performanceTimer = timer
        stepPerformance()
        return true
    }

    private func stepPerformance() {
        guard var show = performance, let layout, let overlay else { return }
        var step = show.steps[show.index]
        var clip = library.clips[step.clip]!
        var elapsed = now - show.stepStart
        while elapsed >= clip.duration * Double(step.loops) {
            show.index += 1
            if show.index >= show.steps.count {
                performance = nil
                finishPerformance(show.then)
                return
            }
            show.stepStart += clip.duration * Double(step.loops)
            step = show.steps[show.index]
            clip = library.clips[step.clip]!
            elapsed = now - show.stepStart
        }
        performance = show
        let frame = clip.frameIndex(at: elapsed.truncatingRemainder(dividingBy: clip.duration))
        overlay.show(image: clip.frames[frame].image, frame: layout.frame(at: session.player.x))
        if !overlay.isVisible { overlay.orderFrontRegardless() }
    }

    private func stopPerformance(resume: Bool = true) {
        performance = nil
        performanceTimer?.invalidate()
        performanceTimer = nil
        if resume { finishPerformance(.none) }
    }

    private func finishPerformance(_ then: Performance.Then) {
        performanceTimer?.invalidate()
        performanceTimer = nil
        session.player.settle()
        session.carried = false
        trickCooldown = now + 8
        switch then {
        case .none: break
        case .cheekRubTwice: play([.init(clip: "cheek-rub", loops: 2)])
        case .pounce(let target):
            guard let layout else { break }
            let player = session.player
            let x = min(max(target, layout.horizontalRange.lowerBound), layout.horizontalRange.upperBound)
            let direction: Direction = x >= player.x ? .right : .left
            begin(.jump(from: CGPoint(x: player.x, y: layout.groundY), to: CGPoint(x: x, y: layout.groundY),
                        facing: direction, landing: surface, now: now))
            return
        }
        present()
        schedule()
    }

    /// Belly-up: roll onto her back, wiggle, roll back.
    private func bellyUp() -> Bool {
        guard has("belly-up-right"), has("roll-onto-back"), has("roll-off-back") else { return false }
        return play([.init(clip: "roll-onto-back", loops: 1), .init(clip: "belly-up-right", loops: 4),
                     .init(clip: "roll-off-back", loops: 1)])
    }

    private var idle: Bool {
        flight == nil && performance == nil && overlay?.isDragging != true && session.autonomous
            && !session.isSuspended && !session.player.isDemo && session.manualActivity == nil
            && pendingJump == nil && attentionWalkTarget == nil
    }

    // MARK: - Mouse: stroking, slow blink, chasing

    private func watchMouse(at time: TimeInterval) {
        guard let overlay, let layout else { return }
        let mouse = NSEvent.mouseLocation
        let moved = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y)
        lastMouse = mouse
        if moved > 1.5 { mouseStillSince = time }
        let player = session.player

        // Stroking her with the pointer, or resting the pointer on her.
        if overlay.hits(mouse) {
            if hoverSince == nil {
                hoverSince = time
                strokeDistance = 0
                strokeWindowStart = time
            }
            if time - strokeWindowStart > 1.2 {
                strokeDistance = 0
                strokeWindowStart = time
            }
            strokeDistance += moved
            guard idle || (performance == nil && flight == nil && player.isSeated), time >= trickCooldown,
                  player.isSeated else { return }
            if strokeDistance > 160 {
                strokeDistance = 0
                strokes = strokes.filter { time - $0 < 25 } + [time]
                if strokes.count >= 3, Double.random(in: 0..<1) < 0.6, bellyUp() {
                    strokes = []
                } else {
                    play([.init(clip: "cheek-rub", loops: 1)])
                }
            } else if let since = hoverSince, time - since > 1.6, time - mouseStillSince > 1.2 {
                hoverSince = time + 30 // once per visit
                play([.init(clip: "slow-blink", loops: 1)])
            }
            return
        }
        hoverSince = nil

        // Chasing the pointer when it rests near her ground line.
        guard idle, player.isSeated, time >= chaseCooldown, time - mouseStillSince > 0.5,
              time - mouseStillSince < 4, has("hunt-right") else { return }
        let dx = mouse.x - player.x
        guard abs(mouse.y - layout.groundY) < 45, (70...380).contains(abs(dx)),
              layout.horizontalRange.contains(mouse.x) else { return }
        chaseCooldown = time + 40
        let direction: Direction = dx > 0 ? .right : .left
        play([.init(clip: "hunt-\(direction.rawValue)", loops: 3)], then: .pounce(mouse.x))
    }

    // MARK: - Idle tricks and asking for attention

    private func idleTricks(at time: TimeInterval) -> Bool {
        guard session.player.isSeated, time >= nextIdleTrick else { return false }
        nextIdleTrick = time + Double.random(in: 50...130)
        let roll = Double.random(in: 0..<1)
        let facing = session.player.facing.rawValue
        if roll < 0.5 { return play([.init(clip: "groom", loops: 1)]) }
        if roll < 0.8 { return play([.init(clip: "knead-\(facing)", loops: 4)]) }
        return play([.init(clip: "slow-blink", loops: 1)])
    }

    /// While you type for a while she comes to your window and asks for attention,
    /// the way Luna climbs onto an arm.
    private func askForAttention(at time: TimeInterval, layout: OverlayLayout, screen: NSScreen) -> Bool {
        let idleKeys = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        if idleKeys > 4 {
            typingSince = nil
            return false
        }
        if typingSince == nil { typingSince = time }
        guard let since = typingSince, time - since > 45, time >= attentionCooldown,
              session.player.isSeated, has("cheek-rub") else { return false }
        attentionCooldown = time + Double.random(in: 240...480)
        let player = session.player
        let mouseX = NSEvent.mouseLocation.x
        let windows = WindowScanner.windows()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let window = windows.first(where: { $0.pid == front }), hasRoom(above: window, on: screen)
        else { return play([.init(clip: "cheek-rub", loops: 1)]) }
        let inset = layout.canvas.width * 0.3
        if case .window(let id) = surface, id == window.id {
            let x = min(max(mouseX, layout.horizontalRange.lowerBound), layout.horizontalRange.upperBound)
            attentionWalkTarget = x
            session.holding = true
            if abs(x - player.x) > 6 {
                change { player.select(.walk(x > player.x ? .right : .left), destination: x) }
            }
            return true
        }
        guard case .floor = surface else { return false }
        let low = max(window.frame.minX + inset, layout.horizontalRange.lowerBound)
        let high = min(window.frame.maxX - inset, layout.horizontalRange.upperBound)
        guard low < high else { return false }
        let x = min(max(mouseX, low), high)
        guard WindowScanner.topIsVisible(window, at: x, in: windows) else { return false }
        pendingJump = PendingJump(x: x, window: window)
        attentionAfterLanding = true
        session.holding = true
        if abs(x - player.x) > 6 {
            change { player.select(.walk(x > player.x ? .right : .left), destination: x) }
        }
        return true
    }

    private func checkPerch() {
        guard case .window(let id) = surface, flight == nil, overlay?.isDragging != true,
              !session.paused else { return }
        let windows = WindowScanner.windows()
        guard let window = windows.first(where: { $0.id == id }) else {
            DebugLog.write("perch lost: window \(id) gone")
            leaveWindow(jump: false) // The window closed or was minimised.
            return
        }
        if WindowScanner.topIsVisible(window, at: session.player.x, in: windows) {
            coveredSince = nil
        } else {
            // Another window now covers her spot; hop down after a moment.
            if coveredSince == nil { coveredSince = now }
            if let since = coveredSince, now - since > 1.2 {
                DebugLog.write("perch covered at x=\(Int(session.player.x)); hopping down")
                leaveWindow(jump: true)
                return
            }
        }
        guard let old = perchedWindow, old.frame != window.frame else {
            perchedWindow = window
            return
        }
        advancePlayback()
        session.player.shift(by: window.frame.minX - old.frame.minX)
        perchedWindow = window
        updateLayout()
        present()
    }

    private func exploreDelay() -> TimeInterval {
        let factor: Double = switch session.level { case .calm: 1.6; case .normal: 1; case .active: 0.6 }
        return Double.random(in: 25...70) * factor
    }

    private func cancelPendingJump() {
        pendingJump = nil
        attentionAfterLanding = false
        attentionWalkTarget = nil
        session.holding = false
    }

    private func exploreTick() {
        guard explore, flight == nil, performance == nil, overlay?.isDragging != true, session.autonomous,
              !session.isSuspended, !session.player.isDemo, session.manualActivity == nil,
              let layout, let screen = NSScreen.screens.first else { return }
        let player = session.player
        if let target = attentionWalkTarget {
            if player.isWalking { return }
            attentionWalkTarget = nil
            session.holding = false
            if player.isSeated, abs(player.x - target) <= 8 {
                play([.init(clip: "cheek-rub", loops: 2)])
            }
            return
        }
        if let pending = pendingJump {
            if player.isWalking { return }
            guard player.isSeated, abs(player.x - pending.x) <= 6 else {
                cancelPendingJump()
                return
            }
            let windows = WindowScanner.windows()
            guard let window = windows.first(where: { $0.id == pending.window.id }),
                  WindowScanner.topIsVisible(window, at: player.x, in: windows),
                  hasRoom(above: window, on: screen)
            else {
                cancelPendingJump()
                return
            }
            advancePlayback()
            let end = CGPoint(x: player.x + player.facing.sign * 24, y: window.frame.maxY - 1)
            begin(.jump(from: CGPoint(x: player.x, y: layout.groundY), to: end, facing: player.facing,
                        landing: .window(window.id), now: now))
            return
        }
        guard performance == nil else { return }
        if askForAttention(at: now, layout: layout, screen: screen) { return }
        if idleTricks(at: now) { return }
        guard player.isSeated, now >= nextExplore else { return }
        nextExplore = now + exploreDelay()
        switch surface {
        case .floor:
            guard Double.random(in: 0..<1) < 0.6 else { return }
            let windows = WindowScanner.windows()
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard let window = windows.first(where: { $0.pid == front }) ?? windows.first,
                  hasRoom(above: window, on: screen),
                  window.frame.maxY > layout.groundY + 60 else { return }
            let inset = layout.canvas.width * 0.3
            let low = max(window.frame.minX + inset, layout.horizontalRange.lowerBound)
            let high = min(window.frame.maxX - inset, layout.horizontalRange.upperBound)
            guard low < high else { return }
            let x = min(max(player.x + CGFloat.random(in: -150...150), low), high)
            guard WindowScanner.topIsVisible(window, at: x, in: windows) else { return }
            pendingJump = PendingJump(x: x, window: window)
            session.holding = true
            if abs(x - player.x) > 6 {
                change { player.select(.walk(x > player.x ? .right : .left), destination: x) }
            }
        case .window:
            guard Double.random(in: 0..<1) < 0.4 else { return }
            leaveWindow(jump: true)
        }
    }
}

func runtimeURL() -> URL {
    let arguments = CommandLine.arguments
    if arguments.count == 3, arguments[1] == "--runtime" {
        return URL(fileURLWithPath: arguments[2])
    }
    return Bundle.main.resourceURL!.appendingPathComponent("runtime/runtime.json")
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--validate-character" {
    do {
        let runtime = URL(fileURLWithPath: CommandLine.arguments[2])
        let library = try SpriteLibrary(metadataURL: runtime)
        let profile = try BehaviorProfile.load(beside: runtime)
        _ = try PetPlayer(library: library, walkSpeed: profile.walkSourcePixelsPerSecond, seed: 1)
        print("PASS: native character runtime loaded")
        exit(EXIT_SUCCESS)
    } catch {
        fputs("Native character validation failed: \(error.localizedDescription)\n", stderr)
        exit(EXIT_FAILURE)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
do {
    let runtime = runtimeURL()
    let library = try SpriteLibrary(metadataURL: runtime)
    let preferences = PetPreferences(defaults: PetPreferences.defaults(forBundleIdentifier: Bundle.main.bundleIdentifier))
    let profile = try BehaviorProfile.load(beside: runtime)
    let player = try PetPlayer(library: library, walkSpeed: profile.walkSourcePixelsPerSecond)
    if profile.startAsleep == true { player.startSleeping() }
    let session = PetSession(player: player, scheduler: BehaviorScheduler(profile: profile, capabilities: player.capabilities),
                             autonomous: preferences.autonomous, level: preferences.level)
    let delegate = AppDelegate(library: library, session: session, preferences: preferences,
                               explore: profile.exploreWindows ?? false,
                               name: profile.name.flatMap { $0.isEmpty ? nil : $0 } ?? "DeskLoaf")
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
} catch {
    let alert = NSAlert()
    alert.messageText = "DeskLoaf could not load its character"
    alert.informativeText = error.localizedDescription
    alert.runModal()
    exit(EXIT_FAILURE)
}
