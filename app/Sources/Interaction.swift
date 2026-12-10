import AppKit

/// A normal application window on screen, in Cocoa screen coordinates (origin bottom-left).
struct DesktopWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect
}

/// Reads the on-screen windows, front to back. Window bounds are available without any
/// extra permission; titles and contents are never read.
enum WindowScanner {
    static func windows() -> [DesktopWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]],
              let mainHeight = NSScreen.screens.first?.frame.height
        else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != ownPID,
                  let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  ((info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0.1,
                  bounds.width >= 200, bounds.height >= 120
            else { return nil }
            let frame = CGRect(x: bounds.minX, y: mainHeight - bounds.maxY,
                               width: bounds.width, height: bounds.height)
            return DesktopWindow(id: number, pid: pid, frame: frame)
        }
    }

    /// True when the top edge of `window` at `x` is not hidden behind a window in front of it.
    static func topIsVisible(_ window: DesktopWindow, at x: CGFloat, in windows: [DesktopWindow]) -> Bool {
        let point = CGPoint(x: x, y: window.frame.maxY - 2)
        for other in windows {
            if other.id == window.id { return true }
            if other.frame.contains(point) { return false }
        }
        return true
    }
}

/// Where the pet stands.
enum Surface: Equatable {
    case floor
    case window(CGWindowID)
}

/// A jump or a fall, drawn by moving the overlay along a curve.
struct Flight {
    enum Kind { case jump, fall }

    let kind: Kind
    let start: CGPoint
    let end: CGPoint
    let duration: TimeInterval
    let began: TimeInterval
    let facing: Direction
    let landing: Surface

    static func jump(from start: CGPoint, to end: CGPoint, facing: Direction,
                     landing: Surface, now: TimeInterval) -> Flight {
        let height = abs(end.y - start.y)
        let duration = min(0.9, 0.38 + Double(height) / 2200)
        return Flight(kind: .jump, start: start, end: end, duration: duration, began: now,
                      facing: facing, landing: landing)
    }

    static func fall(from start: CGPoint, to end: CGPoint, facing: Direction,
                     landing: Surface, now: TimeInterval) -> Flight {
        let gravity: Double = 2600
        let height = Double(max(0, start.y - end.y))
        let duration = max(0.12, (2 * height / gravity).squareRoot())
        return Flight(kind: .fall, start: start, end: end, duration: duration, began: now,
                      facing: facing, landing: landing)
    }

    func progress(at now: TimeInterval) -> Double {
        min(1, max(0, (now - began) / duration))
    }

    func position(at now: TimeInterval) -> CGPoint {
        let t = CGFloat(progress(at: now))
        let x = start.x + (end.x - start.x) * t
        switch kind {
        case .fall:
            return CGPoint(x: x, y: start.y + (end.y - start.y) * t * t)
        case .jump:
            let arc = max(40, abs(end.y - start.y) * 0.35)
            return CGPoint(x: x, y: start.y + (end.y - start.y) * t + 4 * arc * t * (1 - t))
        }
    }
}

/// Writes short diagnostics to ~/luna-deskloaf/debug.log when that folder exists.
enum DebugLog {
    private static let url: URL? = {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("luna-deskloaf")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return folder.appendingPathComponent("debug.log")
    }()

    static func write(_ message: String) {
        guard let url else { return }
        let line = "\(Date()) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

/// A short sequence of extra clips (grooming, kneading, belly-up...) played in place
/// while the regular behavior waits.
struct Performance {
    struct Step {
        let clip: String
        let loops: Int
    }

    let steps: [Step]
    var index = 0
    var stepStart: TimeInterval
    let then: Then

    enum Then { case none, pounce(CGFloat), cheekRubTwice }
}
