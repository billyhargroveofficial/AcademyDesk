import AcademyDeskCore
import AppKit
import SwiftUI

/// Decorative overlay view that NEVER intercepts clicks or hit-tests (used for circular button highlights & color dots).
@MainActor
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Non-focus-stealing pill button with balanced horizontal padding and subtle native hover/press micro-animation
/// for floating Liquid Glass capsules.
@MainActor
final class GlassPillButton: NSButton {
    var horizontalPadding: CGFloat = 0
    private let hoverOverlay = PassThroughView()
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered: Bool = false
    private var isPressedDown: Bool = false

    override var acceptsFirstResponder: Bool { false }
    override func becomeFirstResponder() -> Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        installHoverOverlay()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installHoverOverlay()
    }

    private func installHoverOverlay() {
        wantsLayer = true
        hoverOverlay.wantsLayer = true
        hoverOverlay.layer?.backgroundColor = NSColor.clear.cgColor
        hoverOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hoverOverlay, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            hoverOverlay.topAnchor.constraint(equalTo: topAnchor),
            hoverOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            hoverOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            hoverOverlay.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    override func layout() {
        super.layout()
        if let r = layer?.cornerRadius, r > 0 {
            hoverOverlay.layer?.cornerRadius = r
            hoverOverlay.layer?.cornerCurve = layer?.cornerCurve ?? .continuous
        } else {
            hoverOverlay.layer?.cornerRadius = min(bounds.width, bounds.height) * 0.5
            hoverOverlay.layer?.cornerCurve = .continuous
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard isEnabled else { return }
        isHovered = true
        updateHoverVisual()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        isPressedDown = false
        updateHoverVisual()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        isPressedDown = flag && isEnabled
        updateHoverVisual()
    }

    private func updateHoverVisual() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let targetColor: CGColor
        if !isEnabled {
            targetColor = NSColor.clear.cgColor
        } else if isPressedDown {
            targetColor = (isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.11)).cgColor
        } else if isHovered {
            targetColor = (isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.06)).cgColor
        } else {
            targetColor = NSColor.clear.cgColor
        }

        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduce {
            hoverOverlay.layer?.backgroundColor = targetColor
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(isPressedDown ? 0.06 : 0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            hoverOverlay.layer?.backgroundColor = targetColor
            CATransaction.commit()
        }
    }

    override var intrinsicContentSize: NSSize {
        var s = super.intrinsicContentSize
        if horizontalPadding > 0 {
            s.width += horizontalPadding * 2
        }
        return s
    }
}

/// Single source of truth for ink palette across Canvas rendering, Tool Dock dot, and SwiftUI Popover swatches.
enum InkColorPalette {
    static func nsColor(_ id: InkColorID, dark: Bool, isHighlighter: Bool = false) -> NSColor {
        let base: NSColor
        switch id {
        case .primary:
            base = dark
                ? NSColor(srgbRed: 0.937, green: 0.937, blue: 0.945, alpha: 1) // #EFEFF1
                : NSColor(srgbRed: 0.125, green: 0.129, blue: 0.141, alpha: 1) // #202124
        case .blue:
            base = dark
                ? NSColor(srgbRed: 0.553, green: 0.706, blue: 1.000, alpha: 1) // #8DB4FF
                : NSColor(srgbRed: 0.192, green: 0.369, blue: 0.706, alpha: 1) // #315EB4
        case .coral:
            base = dark
                ? NSColor(srgbRed: 1.000, green: 0.612, blue: 0.569, alpha: 1) // #FF9C91
                : NSColor(srgbRed: 0.698, green: 0.275, blue: 0.255, alpha: 1) // #B24641
        case .amber:
            base = dark
                ? NSColor(srgbRed: 0.922, green: 0.757, blue: 0.455, alpha: 1) // #EBC174
                : NSColor(srgbRed: 0.537, green: 0.365, blue: 0.094, alpha: 1) // #895D18
        case .green:
            base = dark
                ? NSColor(srgbRed: 0.529, green: 0.784, blue: 0.659, alpha: 1) // #87C8A8
                : NSColor(srgbRed: 0.196, green: 0.435, blue: 0.333, alpha: 1) // #326F55
        case .purple:
            base = dark
                ? NSColor(srgbRed: 0.737, green: 0.667, blue: 0.925, alpha: 1) // #BCAAEC
                : NSColor(srgbRed: 0.443, green: 0.322, blue: 0.639, alpha: 1) // #7152A3
        }
        if isHighlighter {
            if id == .primary {
                return dark
                    ? NSColor(srgbRed: 0.98, green: 0.84, blue: 0.34, alpha: 0.30)
                    : NSColor(srgbRed: 0.99, green: 0.86, blue: 0.22, alpha: 0.36)
            }
            return base.withAlphaComponent(dark ? 0.32 : 0.30)
        }
        return base
    }

    static func swiftUIColor(_ id: InkColorID, dark: Bool) -> Color {
        Color(nsColor: nsColor(id, dark: dark, isHighlighter: false))
    }
}

/// Shared factory for native macOS 27 Liquid Glass capsules & surfaces (`NSGlassEffectView` with macOS 15 fallback).
@MainActor
enum GlassChromeFactory {
    static func makeSurface(
        containing content: NSView,
        cornerRadius: CGFloat,
        interactive: Bool
    ) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.tintColor = nil
            glass.cornerRadius = cornerRadius
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = interactive
            }
            glass.contentView = content
            glass.translatesAutoresizingMaskIntoConstraints = false
            return glass
        } else {
            let vfx = NSVisualEffectView()
            vfx.material = .popover
            vfx.blendingMode = .withinWindow
            vfx.state = .active
            vfx.wantsLayer = true
            vfx.layer?.cornerRadius = cornerRadius
            vfx.layer?.cornerCurve = .continuous
            vfx.layer?.masksToBounds = true
            vfx.translatesAutoresizingMaskIntoConstraints = false
            vfx.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: vfx.topAnchor),
                content.bottomAnchor.constraint(equalTo: vfx.bottomAnchor),
                content.leadingAnchor.constraint(equalTo: vfx.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: vfx.trailingAnchor)
            ])
            return vfx
        }
    }

    static func makeCapsule(
        containing stack: NSStackView,
        height: CGFloat = 30,
        verticalPad: CGFloat = 2,
        leadingPad: CGFloat = 5,
        trailingPad: CGFloat = 5,
        interactive: Bool = true
    ) -> NSView {
        let inner = NSView()
        inner.translatesAutoresizingMaskIntoConstraints = false
        inner.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: inner.topAnchor, constant: verticalPad),
            stack.bottomAnchor.constraint(equalTo: inner.bottomAnchor, constant: -verticalPad),
            stack.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: leadingPad),
            stack.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -trailingPad)
        ])
        return makeSurface(containing: inner, cornerRadius: height * 0.5, interactive: interactive)
    }

    static func makeDivider(height: CGFloat = 14) -> NSView {
        let d = NSView()
        d.wantsLayer = true
        d.layer?.backgroundColor = NSColor.separatorColor.cgColor
        d.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            d.widthAnchor.constraint(equalToConstant: 1),
            d.heightAnchor.constraint(equalToConstant: height)
        ])
        return d
    }
}
