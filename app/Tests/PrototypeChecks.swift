import AppKit

@main
struct PrototypeChecks {
    private struct FailedCheck: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw FailedCheck(message: message) }
    }

    static func main() throws {
        let library = try SpriteLibrary(metadataURL: URL(fileURLWithPath: CommandLine.arguments[1]))
        try checkSprites(library)
        try checkPlayer(library)
        try checkLayout(library)
        let legacy = try SpriteLibrary(metadataURL: URL(fileURLWithPath: CommandLine.arguments[3]))
        let legacyPlayer = try PetPlayer(library: legacy, seed: 4)
        legacyPlayer.toggleDemo()
        try expect(legacy.clips["loaf-idle"] == nil && legacyPlayer.isDemo,
                   "Profiles and runtimes without loaf assets should keep the M3 demo working.")
        print("PASS: M1 loading and timing, transition routing, two-way motion, demo, and overlay layout")
        try checkBehavior(library)
        try checkOptionalClips()
    }

    private static func checkSprites(_ library: SpriteLibrary) throws {
        let m1 = ["walk-right", "seated-idle", "stand-right", "sleeping-idle", "lie-down", "stretch",
                  "yawn", "sit-right", "stand-left", "sit-left", "walk-left", "wake-up"]
        try expect(Set(m1).isSubset(of: library.clips.keys) && library.clips.count == 17,
                   "Expected the 12 unchanged M1 clips and five additive M3.1 clips.")
        try expect(library.clips["loaf-to-seated"]!.frames.map(\.duration)
                   == library.clips["seated-to-loaf"]!.frames.reversed().map(\.duration),
                   "P10 reverse must reverse frame durations with frames.")
        try expect(library.clips["sleep-to-loaf"]!.frames.map(\.duration)
                   == library.clips["loaf-to-sleep"]!.frames.reversed().map(\.duration),
                   "P11 reverse must reverse frame durations with frames.")
        try expect(library.clips["seated-to-loaf"]!.frames.map(\.duration)
                   == [0.45, 0.14, 0.25, 0.09, 0.08, 0.45]
                   && library.clips["loaf-to-sleep"]!.frames.map(\.duration)
                   == [0.45, 0.16, 0.16, 0.14, 0.14, 0.45],
                   "Packaged P10/P11 must preserve their approved unequal timings.")
        try expect(library.canvas == CGSize(width: 576, height: 512), "Unexpected M1 canvas.")
        try expect(library.topLeftAnchor == CGPoint(x: 288, y: 410), "Unexpected M1 anchor.")
        try expect(library.referenceHeight == 351, "Unexpected neutral seated silhouette height.")
        let walk = library.clips["walk-right"]!
        try expect(walk.frameIndex(at: 0.099) == 0 && walk.frameIndex(at: 0.1) == 1,
                   "Walk frames should advance at 100 ms.")
        try expect(walk.frameIndex(at: walk.duration) == 0, "Walk should loop.")
        let wake = library.clips["wake-up"]!
        try expect(wake.frameIndex(at: 0.189) == 0 && wake.frameIndex(at: 0.19) == 1
                   && wake.frameIndex(at: 0.389) == 1 && wake.frameIndex(at: 0.391) == 2,
                   "Wake-up should respect the unequal reverse-frame durations.")
        try expect(wake.frameIndex(at: wake.duration + 1) == wake.frames.count - 1,
                   "A one-shot should hold its final frame after its duration.")
    }

    private static func checkPlayer(_ library: SpriteLibrary) throws {
        let player = try PetPlayer(library: library)
        player.setStage(range: 0...1000, scale: 0.25, initialX: 500)
        try expect(player.clipID == "seated-idle" && player.frameIndex == 0,
                   "Default pose should be seated neutral.")
        player.advance(by: 2.1)
        try expect(player.frameIndex == 0, "Seated blink should wait for the metadata interval.")
        player.select(.sleep)
        player.advance(by: library.clips["lie-down"]!.duration - 0.01)
        try expect(player.clipID == "lie-down" && player.frameIndex == 5,
                   "Lie-down should play its last frame before sleeping.")
        player.advance(by: 0.02)
        try expect(player.clipID == "sleeping-idle", "Lie-down should lead to sleep.")
        player.select(.walk(.right))
        try expect(player.clipID == "wake-up", "Sleep to walk should wake first.")
        player.advance(by: library.clips["wake-up"]!.duration + 0.01)
        try expect(player.clipID == "stand-right" && player.x == 500, "The pet should stand in place.")
        player.advance(by: library.clips["stand-right"]!.duration + 0.24)
        try expect(player.clipID == "walk-right" && abs(player.x - 511.25) < 0.001,
                   "Walking right should use elapsed time and the shared scale.")
        player.select(.walk(.left))
        player.advance(by: 0.35)
        try expect(player.clipID == "sit-right", "Reverse direction through the right sit clip.")
        player.advance(by: library.clips["sit-right"]!.duration + 0.01)
        try expect(player.clipID == "stand-left", "Start the opposite direction from seated.")
        let turnaround = player.x
        player.advance(by: library.clips["stand-left"]!.duration + 0.24)
        try expect(player.clipID == "walk-left" && abs(player.x - (turnaround - 11.25)) < 0.001,
                   "Walking left should translate at the same speed.")
        player.setStage(range: (player.x - 2)...1000, scale: 0.25)
        let edge = player.x - 2
        player.advance(by: 2)
        try expect(player.x == edge && player.clipID == "seated-idle",
                   "At the edge, stop translating and sit.")
        for (activity, clipID) in [(Activity.stretch, "stretch"), (.yawn, "yawn")] {
            player.select(activity)
            try expect(player.clipID == clipID, "Selection should play \(clipID).")
            player.advance(by: library.clips[clipID]!.duration + 0.01)
            try expect(player.clipID == "seated-idle", "\(clipID) should return to seated.")
        }

        player.setStage(range: 0...1000, scale: 0.25, initialX: 500)
        player.toggleDemo()
        var visited: Set<String> = []
        for _ in 0..<20_000 {
            visited.insert(player.clipID)
            player.advance(by: 1.0 / 60)
        }
        try expect(player.isDemo && Set(library.clips.keys).isSubset(of: visited),
                   "The opt-in demo should visit every packaged clip: \(Set(library.clips.keys).subtracting(visited))")
        player.select(.seated)
        player.advance(by: 5)
        try expect(!player.isDemo && player.clipID == "seated-idle",
                   "Manual selection should stop the demo and complete the current handoff.")
    }

    private static func checkLayout(_ library: SpriteLibrary) throws {
        let screen = CGRect(x: 0, y: 40, width: 1440, height: 840)
        for height: CGFloat in [64, 96, 128] {
            let layout = OverlayLayout(library: library, height: height, visibleFrame: screen,
                                       backingScale: 2)
            let frame = layout.frame(at: 720.13)
            for coordinate in [frame.minX, frame.minY, frame.maxX, frame.maxY] {
                try expect((coordinate * 2).rounded() == coordinate * 2,
                           "Overlay edges should land on Retina backing pixels.")
            }
            try expect(abs(library.referenceHeight * layout.scale - height) < 0.001,
                       "Size should scale the neutral silhouette.")
            try expect(abs(frame.minY + layout.anchor.y - 40) <= 0.25,
                       "The ground anchor should stay fixed when resizing.")
            for offset: CGFloat in [-9, -1, 1, 12] {
                let dockHidden = screen.offsetBy(dx: 0, dy: -36)
                let adjusted = OverlayLayout(library: library, height: height, visibleFrame: dockHidden,
                                             backingScale: 2, groundOffset: offset)
                let placed = adjusted.frame(at: 720.13)
                try expect(abs(placed.minY + adjusted.anchor.y - dockHidden.minY - offset) <= 0.25,
                           "Ground offset must stay an absolute point adjustment after resizing or Dock changes.")
            }
            try expect(layout.frame(at: layout.horizontalRange.lowerBound).minX >= screen.minX
                       && layout.frame(at: layout.horizontalRange.upperBound).maxX <= screen.maxX + 0.25,
                       "Movement should stay inside the visible horizontal area.")
        }
    }
}
