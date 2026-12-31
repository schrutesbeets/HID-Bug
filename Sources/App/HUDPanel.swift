import AppKit
import HIDBugCore

@MainActor
final class HUDPanel: NSPanel {
    static let compactSize = CGSize(width: 142, height: 32)
    static let agendaSize = CGSize(width: 344, height: 468)
    static let settingsSize = CGSize(width: 364, height: 540)
    private static let dragThreshold: CGFloat = 4.0
    private static let screenPadding: CGFloat = 8.0
    private static let headerDragHeight: CGFloat = 44.0
    private static let compactPowerButtonHitWidth: CGFloat = 28.0

    var currentMode: HUDMode = .compact
    var onCompactClick: (() -> Void)?
    var onOriginPersisted: ((CGPoint) -> Void)?
    var onEscapePressed: (() -> Void)?

    private var lastCompactOrigin: CGPoint?
    private var compactMouseDownScreen: CGPoint?
    private var compactMouseDownOrigin: CGPoint?
    private var compactIsDragging = false

    private var headerMouseDownScreen: CGPoint?
    private var headerMouseDownOrigin: CGPoint?
    private var headerIsDragging = false

    init(initialOrigin: CGPoint?) {
        let screen = Self.screenContaining(point: initialOrigin) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultOrigin = CGPoint(
            x: visible.maxX - Self.compactSize.width - 20,
            y: visible.maxY - Self.compactSize.height - 16
        )
        let startOrigin = Self.clamp(
            origin: initialOrigin ?? defaultOrigin,
            size: Self.compactSize,
            to: visible
        )

        super.init(
            contentRect: NSRect(origin: startOrigin, size: Self.compactSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.lastCompactOrigin = startOrigin
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.sharingType = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if currentMode != .compact {
            onEscapePressed?()
        }
    }

    func applyStealth(_ hideFromSharing: Bool) {
        sharingType = hideFromSharing ? .none : .readOnly
    }

    func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system:
            appearance = nil
        case .dark:
            appearance = NSAppearance(named: .darkAqua)
        case .light:
            appearance = NSAppearance(named: .aqua)
        }
    }

    // MARK: - Drag vs Click (4pt threshold)

    override func sendEvent(_ event: NSEvent) {
        if currentMode == .compact {
            switch event.type {
            case .leftMouseDown:
                if event.locationInWindow.x >= (frame.width - Self.compactPowerButtonHitWidth) {
                    compactMouseDownScreen = nil
                    compactMouseDownOrigin = nil
                    compactIsDragging = false
                    super.sendEvent(event)
                    return
                }
                compactMouseDownScreen = NSEvent.mouseLocation
                compactMouseDownOrigin = frame.origin
                compactIsDragging = false
                return

            case .leftMouseDragged:
                guard let downScreen = compactMouseDownScreen,
                      let downOrigin = compactMouseDownOrigin else {
                    super.sendEvent(event)
                    return
                }
                let currentScreen = NSEvent.mouseLocation
                let dx = currentScreen.x - downScreen.x
                let dy = currentScreen.y - downScreen.y
                let distance = hypot(dx, dy)

                if distance >= Self.dragThreshold {
                    compactIsDragging = true
                }

                if compactIsDragging {
                    let proposed = CGPoint(x: downOrigin.x + dx, y: downOrigin.y + dy)
                    let clamped = Self.clampAcrossScreens(origin: proposed, size: frame.size)
                    setFrameOrigin(clamped)
                    lastCompactOrigin = clamped
                }
                return

            case .leftMouseUp:
                guard compactMouseDownScreen != nil else {
                    super.sendEvent(event)
                    return
                }
                let wasDragging = compactIsDragging
                compactMouseDownScreen = nil
                compactMouseDownOrigin = nil
                compactIsDragging = false

                if wasDragging {
                    let finalOrigin = frame.origin
                    lastCompactOrigin = finalOrigin
                    onOriginPersisted?(finalOrigin)
                } else {
                    onCompactClick?()
                }
                return

            default:
                break
            }
        } else {
            // Allow dragging expanded HUD from its top header bar (outside buttons)
            switch event.type {
            case .leftMouseDown:
                let locInWindow = event.locationInWindow
                let inHeaderBand = locInWindow.y >= (frame.height - Self.headerDragHeight)
                let inLeftOrRightControls: Bool
                if currentMode == .agenda {
                    inLeftOrRightControls = locInWindow.x >= (frame.width - 96)
                } else {
                    inLeftOrRightControls = locInWindow.x <= 84 || locInWindow.x >= (frame.width - 44)
                }
                if inHeaderBand && !inLeftOrRightControls {
                    headerMouseDownScreen = NSEvent.mouseLocation
                    headerMouseDownOrigin = frame.origin
                    headerIsDragging = false
                } else {
                    headerMouseDownScreen = nil
                    headerMouseDownOrigin = nil
                    headerIsDragging = false
                }

            case .leftMouseDragged:
                if let downScreen = headerMouseDownScreen,
                   let downOrigin = headerMouseDownOrigin {
                    let currentScreen = NSEvent.mouseLocation
                    let dx = currentScreen.x - downScreen.x
                    let dy = currentScreen.y - downScreen.y
                    if headerIsDragging || hypot(dx, dy) >= Self.dragThreshold {
                        headerIsDragging = true
                        let proposed = CGPoint(x: downOrigin.x + dx, y: downOrigin.y + dy)
                        let clamped = Self.clampAcrossScreens(origin: proposed, size: frame.size)
                        setFrameOrigin(clamped)
                        updateAnchoredCompactOrigin(fromExpandedFrame: NSRect(origin: clamped, size: frame.size))
                        return
                    }
                }

            case .leftMouseUp:
                if headerIsDragging {
                    headerIsDragging = false
                    headerMouseDownScreen = nil
                    headerMouseDownOrigin = nil
                    if let anchor = lastCompactOrigin {
                        onOriginPersisted?(anchor)
                    }
                    return
                }
                headerMouseDownScreen = nil
                headerMouseDownOrigin = nil

            default:
                break
            }
        }

        super.sendEvent(event)
    }

    // MARK: - Edge-Aware Morphing & Screen Clamping

    func transition(to mode: HUDMode, animated: Bool = true) {
        let previousMode = currentMode
        if previousMode == .compact && mode != .compact {
            lastCompactOrigin = frame.origin
        }

        currentMode = mode
        let targetScreen = Self.screenContaining(rect: frame) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let rawSize: CGSize
        switch mode {
        case .compact:
            rawSize = Self.compactSize
        case .agenda:
            rawSize = Self.agendaSize
        case .settings:
            rawSize = Self.settingsSize
        }

        let targetSize = CGSize(
            width: min(rawSize.width, max(120, visible.width - Self.screenPadding * 2)),
            height: min(rawSize.height, max(32, visible.height - Self.screenPadding * 2))
        )

        let targetOrigin: CGPoint
        if mode == .compact {
            let anchor = lastCompactOrigin ?? frame.origin
            targetOrigin = Self.clamp(origin: anchor, size: targetSize, to: visible)
        } else {
            let anchorRect: NSRect
            if previousMode == .compact {
                anchorRect = frame
            } else {
                anchorRect = NSRect(origin: lastCompactOrigin ?? frame.origin, size: Self.compactSize)
            }

            // Pin horizontally & vertically away from nearest screen edges so expansion never clips
            let targetX: CGFloat
            if anchorRect.midX <= visible.midX {
                targetX = anchorRect.minX
            } else {
                targetX = anchorRect.maxX - targetSize.width
            }

            let targetY: CGFloat
            if anchorRect.midY >= visible.midY {
                targetY = anchorRect.maxY - targetSize.height
            } else {
                targetY = anchorRect.minY
            }

            targetOrigin = Self.clamp(origin: CGPoint(x: targetX, y: targetY), size: targetSize, to: visible)
        }

        let targetFrame = NSRect(origin: targetOrigin, size: targetSize)

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)
                animator().setFrame(targetFrame, display: true)
            }
        } else {
            setFrame(targetFrame, display: true)
        }

        if mode != .compact {
            makeKey()
        }
    }

    func clampToVisibleScreen() {
        let clamped = Self.clampAcrossScreens(origin: frame.origin, size: frame.size)
        if clamped != frame.origin {
            setFrameOrigin(clamped)
            if currentMode == .compact {
                lastCompactOrigin = clamped
                onOriginPersisted?(clamped)
            }
        }
        if let anchor = lastCompactOrigin {
            let clampedAnchor = Self.clampAcrossScreens(origin: anchor, size: Self.compactSize)
            lastCompactOrigin = clampedAnchor
        }
    }

    func resetToDefaultPosition() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let compactOrigin = CGPoint(
            x: visible.maxX - Self.compactSize.width - 20,
            y: visible.maxY - Self.compactSize.height - 16
        )
        lastCompactOrigin = compactOrigin

        if currentMode == .compact {
            setFrame(NSRect(origin: compactOrigin, size: Self.compactSize), display: true, animate: true)
        } else {
            transition(to: currentMode, animated: true)
        }
    }

    private func updateAnchoredCompactOrigin(fromExpandedFrame expanded: NSRect) {
        let screen = Self.screenContaining(rect: expanded) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let anchorX = expanded.midX <= visible.midX
            ? expanded.minX
            : expanded.maxX - Self.compactSize.width
        let anchorY = expanded.midY >= visible.midY
            ? expanded.maxY - Self.compactSize.height
            : expanded.minY
        lastCompactOrigin = Self.clamp(origin: CGPoint(x: anchorX, y: anchorY), size: Self.compactSize, to: visible)
    }

    private static func clampAcrossScreens(origin: CGPoint, size: CGSize) -> CGPoint {
        let proposedCenter = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        let screen = screenContaining(point: proposedCenter)
            ?? screenContaining(rect: NSRect(origin: origin, size: size))
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return origin }
        return clamp(origin: origin, size: size, to: screen.visibleFrame)
    }

    private static func clamp(origin: CGPoint, size: CGSize, to visible: NSRect) -> CGPoint {
        let minX = visible.minX + screenPadding
        let maxX = max(minX, visible.maxX - size.width - screenPadding)
        let minY = visible.minY + screenPadding
        let maxY = max(minY, visible.maxY - size.height - screenPadding)

        return CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    private static func screenContaining(point: CGPoint?) -> NSScreen? {
        guard let point else { return nil }
        return NSScreen.screens.first { $0.frame.contains(point) }
    }

    private static func screenContaining(rect: NSRect) -> NSScreen? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let direct = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return direct
        }
        return NSScreen.screens.max { lhs, rhs in
            let li = lhs.visibleFrame.intersection(rect)
            let ri = rhs.visibleFrame.intersection(rect)
            return (li.width * li.height) < (ri.width * ri.height)
        }
    }
}
