import CoreGraphics
import Foundation
import ImageIO

struct SpriteClip {
    enum Playback: String, Decodable { case loop, once }

    struct Frame {
        let image: CGImage
        let duration: TimeInterval
    }

    let frames: [Frame]
    let playback: Playback
    private let frameEnds: [TimeInterval]

    init(frames: [Frame], playback: Playback) {
        self.frames = frames
        self.playback = playback
        var end: TimeInterval = 0
        frameEnds = frames.map {
            end += $0.duration
            return end
        }
    }

    var duration: TimeInterval { frameEnds.last! }

    func frameIndex(at elapsed: TimeInterval) -> Int {
        let time = playback == .loop ? elapsed.truncatingRemainder(dividingBy: duration) : elapsed
        return frameEnds.firstIndex { time < $0 } ?? frames.count - 1
    }

    func timeToNextFrame(at elapsed: TimeInterval) -> TimeInterval {
        let time = playback == .loop ? elapsed.truncatingRemainder(dividingBy: duration) : elapsed
        return (frameEnds.first { time < $0 } ?? duration) - time
    }
}

struct SpriteLibrary {
    struct Idle {
        let neutral: Int
        let blink: [Int]
        let interval: ClosedRange<TimeInterval>
    }

    private struct Metadata: Decodable {
        struct Animation: Decodable {
            struct Frame: Decodable {
                let rect: [Int]
                let durationMs: Int
            }

            struct Idle: Decodable {
                let neutralFrame: Int
                let blinkFrames: [Int]
                let blinkIntervalMs: [Int]
            }

            let path: String
            let frames: [Frame]
            let playback: SpriteClip.Playback
            let idle: Idle?
        }

        let canvasSize: [Int]
        let anchor: [Int]
        let animations: [String: Animation]
    }

    private struct InvalidRuntime: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    let canvas: CGSize
    let topLeftAnchor: CGPoint
    let referenceHeight: CGFloat
    let clips: [String: SpriteClip]
    let seatedIdle: Idle?

    init(metadataURL: URL) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let metadata = try decoder.decode(Metadata.self, from: Data(contentsOf: metadataURL))
        guard metadata.canvasSize.count == 2, metadata.canvasSize.allSatisfy({ $0 > 0 }),
              metadata.anchor.count == 2,
              zip(metadata.anchor, metadata.canvasSize).allSatisfy({ $0 >= 0 && $0 <= $1 })
        else { throw InvalidRuntime(reason: "Invalid runtime canvas or anchor.") }

        let width = metadata.canvasSize[0]
        let height = metadata.canvasSize[1]
        canvas = CGSize(width: width, height: height)
        topLeftAnchor = CGPoint(x: metadata.anchor[0], y: metadata.anchor[1])

        let directory = metadataURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let directoryPrefix = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        clips = try metadata.animations.mapValues { animation in
            let sheetURL = directory.appendingPathComponent(animation.path).resolvingSymlinksInPath()
            guard !animation.path.hasPrefix("/"), sheetURL.path.hasPrefix(directoryPrefix) else {
                throw InvalidRuntime(reason: "Sheet path escapes runtime directory: \(animation.path).")
            }
            guard let source = CGImageSourceCreateWithURL(sheetURL as CFURL, nil),
                  let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  !animation.frames.isEmpty
            else { throw InvalidRuntime(reason: "Missing sheet or frames for \(animation.path).") }

            let frames = try animation.frames.map { frame in
                // M1 rectangles are top-left pixel edges [left, top, right, bottom].
                let edges = frame.rect
                guard edges.count == 4, edges[0] >= 0, edges[1] >= 0,
                      edges[2] <= sheet.width, edges[3] <= sheet.height,
                      edges[2] > edges[0], edges[3] > edges[1],
                      edges[2] - edges[0] == width, edges[3] - edges[1] == height,
                      frame.durationMs > 0,
                      let image = sheet.cropping(to: CGRect(x: edges[0], y: edges[1],
                                                           width: width, height: height))
                else { throw InvalidRuntime(reason: "Invalid frame in \(animation.path).") }
                return SpriteClip.Frame(image: image, duration: Double(frame.durationMs) / 1000)
            }
            return SpriteClip(frames: frames, playback: animation.playback)
        }

        guard let seated = clips["seated-idle"] else {
            throw InvalidRuntime(reason: "The runtime needs a seated-idle clip for size calibration.")
        }
        if let idle = metadata.animations["seated-idle"]?.idle {
            let interval = idle.blinkIntervalMs
            let indexes = [idle.neutralFrame] + idle.blinkFrames
            guard indexes.allSatisfy({ (1...seated.frames.count).contains($0) }),
                  interval.count == 2, interval[0] > 0, interval[1] >= interval[0]
            else { throw InvalidRuntime(reason: "Invalid seated idle timing.") }
            let neutral = idle.neutralFrame - 1
            var blink = idle.blinkFrames.map { $0 - 1 }
            if blink.last == neutral { blink.removeLast() }
            seatedIdle = Idle(neutral: neutral, blink: blink,
                              interval: Double(interval[0]) / 1000...Double(interval[1]) / 1000)
        } else {
            seatedIdle = nil
        }

        let reference = seated.frames[seatedIdle?.neutral ?? 0].image
        guard let visibleHeight = Self.visibleHeight(of: reference) else {
            throw InvalidRuntime(reason: "The neutral seated frame is empty.")
        }
        referenceHeight = CGFloat(visibleHeight)
    }

    private static func visibleHeight(of image: CGImage) -> Int? {
        let stride = image.width * 4
        guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: stride,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                          | CGBitmapInfo.byteOrder32Big.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.clear(bounds)
        context.draw(image, in: bounds)
        let occupied = (0..<image.height).filter { row in
            (0..<image.width).contains { column in
                bytes[row * stride + column * 4 + 3] != 0
            }
        }
        guard let first = occupied.first, let last = occupied.last else { return nil }
        return last - first + 1
    }
}
