import AppKit

struct OverlayLayout: Equatable {
    let scale: CGFloat
    let canvas: CGSize
    let anchor: CGPoint
    let horizontalRange: ClosedRange<CGFloat>
    private let ground: CGFloat
    private let backingScale: CGFloat

    init(library: SpriteLibrary, height: CGFloat, visibleFrame: CGRect, backingScale: CGFloat,
         groundOffset: CGFloat = 0) {
        scale = height / library.referenceHeight
        canvas = CGSize(width: library.canvas.width * scale, height: library.canvas.height * scale)
        anchor = CGPoint(x: library.topLeftAnchor.x * scale,
                         y: (library.canvas.height - library.topLeftAnchor.y) * scale)
        self.backingScale = backingScale
        ground = visibleFrame.minY + groundOffset
        let left = visibleFrame.minX + anchor.x
        let right = visibleFrame.maxX - (canvas.width - anchor.x)
        horizontalRange = left <= right ? left...right : visibleFrame.midX...visibleFrame.midX
    }

    var groundY: CGFloat { ground }

    func frame(at x: CGFloat) -> CGRect {
        frame(feet: CGPoint(x: x, y: ground))
    }

    /// The overlay frame that puts the sprite's anchor (its feet) at a screen point.
    func frame(feet point: CGPoint) -> CGRect {
        func snap(_ value: CGFloat) -> CGFloat { (value * backingScale).rounded() / backingScale }
        return CGRect(x: snap(point.x - anchor.x), y: snap(point.y - anchor.y),
                      width: snap(canvas.width), height: snap(canvas.height))
    }
}

protocol PetOverlayDelegate: AnyObject {
    func overlayClicked()
    func overlayDragBegan()
    func overlayDragged(to origin: CGPoint)
    func overlayDragEnded()
}

final class PetOverlay: NSPanel {
    private final class SpriteView: NSView {
        var image: CGImage?
        weak var owner: PetOverlay?
        private var pressPoint: CGPoint?
        private var grabOffset: CGPoint = .zero
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let mouse = NSEvent.mouseLocation
            pressPoint = mouse
            grabOffset = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let owner, let pressPoint else { return }
            let mouse = NSEvent.mouseLocation
            if !dragging {
                guard hypot(mouse.x - pressPoint.x, mouse.y - pressPoint.y) >= 4 else { return }
                dragging = true
                owner.isDragging = true
                owner.interactionDelegate?.overlayDragBegan()
            }
            owner.interactionDelegate?.overlayDragged(to: CGPoint(x: mouse.x - grabOffset.x,
                                                                   y: mouse.y - grabOffset.y))
        }

        override func mouseUp(with event: NSEvent) {
            guard let owner, pressPoint != nil else { return }
            pressPoint = nil
            if dragging {
                dragging = false
                owner.isDragging = false
                owner.interactionDelegate?.overlayDragEnded()
            } else {
                owner.interactionDelegate?.overlayClicked()
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.clear(dirtyRect)
            guard let image else { return }
            context.interpolationQuality = .none
            context.draw(image, in: bounds)
        }
    }

    private let spriteView = SpriteView()
    private var lastClip: String?
    private var lastFrame: Int?
    private var alphaCache: [ObjectIdentifier: (width: Int, height: Int, alpha: [UInt8])] = [:]
    weak var interactionDelegate: PetOverlayDelegate?
    fileprivate(set) var isDragging = false

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "DeskLoaf Overlay"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = spriteView
        spriteView.owner = self
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present(_ player: PetPlayer, layout: OverlayLayout) {
        let target = layout.frame(at: player.x)
        let resized = frame.size != target.size
        if frame != target { setFrame(target, display: false) }

        let index = player.frameIndex
        if lastClip != player.clipID || lastFrame != index {
            spriteView.image = player.image
            spriteView.needsDisplay = true
            lastClip = player.clipID
            lastFrame = index
        }
        if resized { spriteView.needsDisplay = true }
    }

    /// Shows a specific frame at a specific place (used while carried or in the air).
    func show(image: CGImage, frame target: CGRect) {
        if frame != target { setFrame(target, display: false) }
        if spriteView.image !== image {
            spriteView.image = image
            spriteView.needsDisplay = true
        }
        lastClip = nil
        lastFrame = nil
    }

    /// Lets clicks reach the pet only over its visible pixels, so the empty part of the
    /// overlay never blocks the windows underneath.
    func updateMouseTransparency() {
        if isDragging {
            ignoresMouseEvents = false
            return
        }
        let mouse = NSEvent.mouseLocation
        let hit = isVisible && frame.contains(mouse) && opaque(at: mouse)
        if ignoresMouseEvents == hit { ignoresMouseEvents = !hit }
    }

    /// True when the point is over the pet's visible pixels.
    func hits(_ point: CGPoint) -> Bool { isVisible && frame.contains(point) && opaque(at: point) }

    private func opaque(at point: CGPoint) -> Bool {
        guard let image = spriteView.image, frame.width > 0, frame.height > 0 else { return false }
        let mask = alphaMask(for: image)
        let column = Int((point.x - frame.minX) / frame.width * CGFloat(mask.width))
        let row = Int((frame.maxY - point.y) / frame.height * CGFloat(mask.height))
        // A small margin makes thin parts such as the tail easier to grab.
        for dy in -1...1 {
            for dx in -1...1 {
                let x = column + dx, y = row + dy
                guard (0..<mask.width).contains(x), (0..<mask.height).contains(y) else { continue }
                if mask.alpha[y * mask.width + x] > 40 { return true }
            }
        }
        return false
    }

    private func alphaMask(for image: CGImage) -> (width: Int, height: Int, alpha: [UInt8]) {
        let key = ObjectIdentifier(image)
        if let cached = alphaCache[key] { return cached }
        let width = max(1, image.width / 4), height = max(1, image.height / 4)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                              | CGBitmapInfo.byteOrder32Big.rawValue) else { return }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var alpha = [UInt8](repeating: 0, count: width * height)
        for index in 0..<(width * height) { alpha[index] = bytes[index * 4 + 3] }
        let mask = (width: width, height: height, alpha: alpha)
        if alphaCache.count > 64 { alphaCache.removeAll() }
        alphaCache[key] = mask
        return mask
    }
}
