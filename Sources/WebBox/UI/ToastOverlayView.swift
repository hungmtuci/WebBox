import AppKit
import QuartzCore
import SwiftUI

/// Coordinates toast presentation across live AppKit overlays without publishing through
/// SwiftUI `ObservableObject` or `withAnimation` transitions.
@MainActor
final class ToastOverlayCoordinator {
    static let shared = ToastOverlayCoordinator()

    private let overlays = NSHashTable<ToastOverlayNSView>.weakObjects()

    private init() {}

    func register(_ overlay: ToastOverlayNSView) {
        overlays.add(overlay)
        if let active = WorkspaceStore.shared.activeToast {
            overlay.present(toast: active, animate: false)
        } else {
            overlay.hideImmediately()
        }
    }

    func unregister(_ overlay: ToastOverlayNSView) {
        overlays.remove(overlay)
    }

    func present(_ toast: WorkspaceToast) {
        for overlay in overlays.allObjects {
            overlay.present(toast: toast, animate: true)
        }
    }

    func dismiss(id: UUID?) {
        for overlay in overlays.allObjects {
            overlay.dismiss(id: id)
        }
    }
}

/// Persistent zero-churn SwiftUI bridge that mounts `ToastOverlayNSView` once at root ZStack level.
/// Because this struct takes no reactive inputs, showing or dismissing toasts never invalidates
/// `MainWorkspaceView.body` or triggers SwiftUI `withAnimation` / `.transition` transactions.
struct ToastOverlayHostView: NSViewRepresentable {
    func makeNSView(context: Context) -> ToastOverlayNSView {
        let view = ToastOverlayNSView()
        ToastOverlayCoordinator.shared.register(view)
        return view
    }

    func updateNSView(_ nsView: ToastOverlayNSView, context: Context) {}

    static func dismantleNSView(_ nsView: ToastOverlayNSView, coordinator: ()) {
        ToastOverlayCoordinator.shared.unregister(nsView)
    }
}

/// Dedicated layer-backed AppKit toast overlay.
/// - Reuses a single pre-allocated pill container (zero subview churn / zero KVO growth).
/// - Completely transparent to `hitTest(_:)` outside the visible toast capsule.
/// - Guaranteed cleanup via monotonic generation token + `DispatchWorkItem` (never depends on CA completion).
final class ToastOverlayNSView: NSView {
    private let pillShadowView = ToastPillContainerView()
    private let materialView = NSVisualEffectView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let revealBadgeView = NSView()
    private let revealBadgeIcon = NSImageView()
    private let revealBadgeLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton()

    private var currentToastID: UUID?
    private var currentRevealURL: URL?
    private var isInteractive: Bool = false
    private var transitionGeneration: UInt64 = 0
    private var pendingFinalizeWorkItem: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
        setupPillHierarchy()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isInteractive, !pillShadowView.isHidden else { return nil }
        let local = convert(point, from: superview)
        guard pillShadowView.frame.contains(local) else { return nil }
        return pillShadowView.hitTest(local) ?? pillShadowView
    }

    override func layout() {
        super.layout()
        if !pillShadowView.isHidden {
            layoutPill()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    // MARK: - Setup

    private func setupPillHierarchy() {
        pillShadowView.wantsLayer = true
        pillShadowView.isHidden = true
        pillShadowView.layer?.opacity = 0.0
        pillShadowView.layer?.masksToBounds = false
        pillShadowView.onPrimaryClick = { [weak self] in
            self?.handlePrimaryPillClick()
        }
        addSubview(pillShadowView)

        materialView.material = .popover
        materialView.blendingMode = .withinWindow
        materialView.state = .active
        materialView.wantsLayer = true
        materialView.layer?.masksToBounds = true
        pillShadowView.addSubview(materialView)

        let checkConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        let checkImg = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(checkConfig)
        checkImg?.isTemplate = true
        iconView.image = checkImg
        iconView.contentTintColor = .systemGreen
        iconView.imageScaling = .scaleProportionallyDown
        iconView.unregisterDraggedTypes()
        iconView.setAccessibilityElement(false)
        materialView.addSubview(iconView)

        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.textColor = .labelColor
        materialView.addSubview(titleLabel)

        subtitleLabel.isEditable = false
        subtitleLabel.isSelectable = false
        subtitleLabel.isBezeled = false
        subtitleLabel.drawsBackground = false
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.usesSingleLineMode = true
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.isHidden = true
        materialView.addSubview(subtitleLabel)

        revealBadgeView.wantsLayer = true
        revealBadgeView.isHidden = true
        materialView.addSubview(revealBadgeView)

        let folderConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let folderImg = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(folderConfig)
        folderImg?.isTemplate = true
        revealBadgeIcon.image = folderImg
        revealBadgeIcon.contentTintColor = .controlAccentColor
        revealBadgeIcon.imageScaling = .scaleProportionallyDown
        revealBadgeIcon.unregisterDraggedTypes()
        revealBadgeIcon.setAccessibilityElement(false)
        revealBadgeView.addSubview(revealBadgeIcon)

        revealBadgeLabel.isEditable = false
        revealBadgeLabel.isSelectable = false
        revealBadgeLabel.isBezeled = false
        revealBadgeLabel.drawsBackground = false
        revealBadgeLabel.maximumNumberOfLines = 1
        revealBadgeLabel.usesSingleLineMode = true
        revealBadgeLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        revealBadgeLabel.textColor = .controlAccentColor
        revealBadgeView.addSubview(revealBadgeLabel)

        let xConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let xImg = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L10n.toastDismiss)?
            .withSymbolConfiguration(xConfig)
        xImg?.isTemplate = true
        closeButton.image = xImg
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.title = ""
        closeButton.target = self
        closeButton.action = #selector(handleCloseButtonClick)
        closeButton.isHidden = true
        materialView.addSubview(closeButton)

        pillShadowView.closeButtonRef = closeButton
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        let isReveal = (currentRevealURL != nil)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            pillShadowView.layer?.shadowColor = NSColor.black.cgColor
            pillShadowView.layer?.shadowOpacity = isReveal ? 0.22 : 0.18
            pillShadowView.layer?.shadowRadius = isReveal ? 12 : 10
            pillShadowView.layer?.shadowOffset = CGSize(width: 0, height: 4)

            materialView.layer?.borderWidth = isReveal ? 1.0 : 0.75
            materialView.layer?.borderColor = isReveal
                ? NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
                : NSColor.labelColor.withAlphaComponent(0.10).cgColor

            revealBadgeView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor

            CATransaction.commit()
        }
    }

    // MARK: - Public Presentation Lifecycle

    func present(toast: WorkspaceToast, animate: Bool) {
        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil
        transitionGeneration &+= 1

        let wasVisible = !pillShadowView.isHidden && isInteractive
        currentToastID = toast.id
        currentRevealURL = toast.revealFileURL
        let isReveal = (toast.revealFileURL != nil)

        if isReveal {
            let checkConfig = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            let checkImg = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(checkConfig)
            checkImg?.isTemplate = true
            iconView.image = checkImg

            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.lineBreakMode = .byTruncatingMiddle
            titleLabel.stringValue = toast.message

            subtitleLabel.stringValue = L10n.revealInFinderBannerHint
            subtitleLabel.isHidden = false

            revealBadgeLabel.stringValue = L10n.revealInFinder
            revealBadgeView.isHidden = false

            closeButton.toolTip = L10n.toastDismiss
            closeButton.setAccessibilityLabel(L10n.toastDismiss)
            closeButton.isHidden = false

            pillShadowView.toolTip = L10n.toastRevealTooltip
        } else {
            let checkConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            let checkImg = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(checkConfig)
            checkImg?.isTemplate = true
            iconView.image = checkImg

            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.stringValue = toast.message

            subtitleLabel.stringValue = ""
            subtitleLabel.isHidden = true

            revealBadgeLabel.stringValue = ""
            revealBadgeView.isHidden = true

            closeButton.isHidden = true

            pillShadowView.toolTip = L10n.toastDismiss
        }

        applyAppearanceColors()

        isHidden = false
        isInteractive = true
        pillShadowView.isHidden = false
        layoutPill()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillShadowView.layer?.removeAllAnimations()
        pillShadowView.layer?.opacity = 1.0
        CATransaction.commit()

        if animate && !wasVisible && canRunVisualAnimation() {
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0.0
            fadeIn.toValue = 1.0
            fadeIn.duration = 0.16
            fadeIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fadeIn.isRemovedOnCompletion = true
            pillShadowView.layer?.add(fadeIn, forKey: "toastFadeIn")

            let slideIn = CABasicAnimation(keyPath: "transform.translation.y")
            slideIn.fromValue = 10.0
            slideIn.toValue = 0.0
            slideIn.duration = 0.20
            slideIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
            slideIn.isRemovedOnCompletion = true
            pillShadowView.layer?.add(slideIn, forKey: "toastSlideIn")
        }

        if let win = window {
            NSAccessibility.post(element: win, notification: .layoutChanged)
        }
    }

    func dismiss(id: UUID?) {
        if let id, currentToastID != id {
            return
        }
        guard currentToastID != nil || !pillShadowView.isHidden else { return }

        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil
        transitionGeneration &+= 1
        let expectedGen = transitionGeneration

        currentToastID = nil
        currentRevealURL = nil
        isInteractive = false

        guard canRunVisualAnimation() else {
            finalizeHiddenState()
            return
        }

        let currentOpacity = pillShadowView.layer?.presentation()?.opacity ?? pillShadowView.layer?.opacity ?? 1.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillShadowView.layer?.removeAllAnimations()
        pillShadowView.layer?.opacity = 0.0
        CATransaction.commit()

        let fadeOut = CABasicAnimation(keyPath: "opacity")
        fadeOut.fromValue = currentOpacity
        fadeOut.toValue = 0.0
        fadeOut.duration = 0.16
        fadeOut.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fadeOut.isRemovedOnCompletion = true
        pillShadowView.layer?.add(fadeOut, forKey: "toastFadeOut")

        // Never depend on CA animation completion callbacks (which can be dropped on occlusion/hide).
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.transitionGeneration == expectedGen else { return }
            self.finalizeHiddenState()
        }
        pendingFinalizeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17, execute: work)
    }

    func hideImmediately() {
        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil
        transitionGeneration &+= 1
        currentToastID = nil
        currentRevealURL = nil
        finalizeHiddenState()
    }

    private func finalizeHiddenState() {
        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil
        isInteractive = false

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillShadowView.layer?.removeAllAnimations()
        pillShadowView.layer?.opacity = 0.0
        CATransaction.commit()

        pillShadowView.isHidden = true
        isHidden = true

        // Clear text content so stale toast text can never linger in the Accessibility tree.
        titleLabel.stringValue = ""
        subtitleLabel.stringValue = ""
        revealBadgeLabel.stringValue = ""

        if let win = window {
            NSAccessibility.post(element: win, notification: .layoutChanged)
        }
    }

    private func canRunVisualAnimation() -> Bool {
        guard NSApp.isActive,
              let win = window,
              win.isVisible,
              !win.isMiniaturized,
              win.occlusionState.contains(.visible) else {
            return false
        }
        return true
    }

    // MARK: - Actions

    private func handlePrimaryPillClick() {
        guard let id = currentToastID else { return }
        if let revealURL = currentRevealURL {
            WorkspaceStore.shared.revealFileInFinder(revealURL)
        }
        WorkspaceStore.shared.dismissToast(id: id)
    }

    @objc private func handleCloseButtonClick() {
        guard let id = currentToastID else { return }
        WorkspaceStore.shared.dismissToast(id: id)
    }

    // MARK: - Layout Calculation

    private func measuredLabelSize(_ label: NSTextField, maxWidth: CGFloat) -> NSSize {
        let measured = label.cell?.cellSize(
            forBounds: NSRect(x: 0, y: 0, width: max(1, maxWidth), height: 100)
        ) ?? label.intrinsicContentSize
        // Add small horizontal breathing room so NSTextFieldCell never clips trailing glyphs
        return NSSize(width: min(maxWidth, ceil(measured.width) + 4), height: ceil(measured.height))
    }

    private func layoutPill() {
        let hostW = bounds.width
        let hostH = bounds.height
        guard hostW >= 40, hostH >= 40 else { return }

        let isReveal = (currentRevealURL != nil)
        let horizontalPad: CGFloat = 16
        let verticalPad: CGFloat = isReveal ? 10 : 9
        let maxPillW = max(160, min(hostW - 32, isReveal ? 680 : 560))

        if isReveal {
            let iconSize: CGFloat = 20
            let closeSize: CGFloat = 18
            let spacing: CGFloat = 10

            let badgeIconSize: CGFloat = 12
            let badgeTextSize = measuredLabelSize(revealBadgeLabel, maxWidth: 160)
            let badgeW = ceil(9 + badgeIconSize + 4 + badgeTextSize.width + 9)
            let badgeH = ceil(max(22, badgeTextSize.height + 8))

            let fixedChromeW = horizontalPad * 2 + iconSize + spacing + spacing + badgeW + spacing + closeSize
            let maxTextW = max(100, min(420, maxPillW - fixedChromeW))

            let titleSize = measuredLabelSize(titleLabel, maxWidth: maxTextW)
            let subSize = measuredLabelSize(subtitleLabel, maxWidth: maxTextW)
            let textW = max(titleSize.width, subSize.width)
            let titleH = titleSize.height
            let subH = subSize.height
            let textStackH = titleH + 1.5 + subH

            let contentH = max(iconSize, max(textStackH, max(badgeH, closeSize)))
            let pillW = ceil(fixedChromeW + textW)
            let pillH = ceil(contentH + verticalPad * 2)

            let pillX = round((hostW - pillW) / 2.0)
            let pillY = round(hostH - 18.0 - pillH)

            CATransaction.begin()
            CATransaction.setDisableActions(true)

            pillShadowView.frame = NSRect(x: pillX, y: pillY, width: pillW, height: pillH)
            materialView.frame = pillShadowView.bounds
            materialView.layer?.cornerRadius = pillH / 2.0
            pillShadowView.layer?.shadowPath = CGPath(
                roundedRect: pillShadowView.bounds,
                cornerWidth: pillH / 2.0,
                cornerHeight: pillH / 2.0,
                transform: nil
            )

            var x = horizontalPad
            iconView.frame = NSRect(x: x, y: round((pillH - iconSize) / 2.0), width: iconSize, height: iconSize)
            x += iconSize + spacing

            // NSVisualEffectView uses standard AppKit bottom-up coordinates (isFlipped == false),
            // so the title sits above the secondary subtitle.
            let textBottom = round((pillH - textStackH) / 2.0)
            subtitleLabel.frame = NSRect(x: x, y: textBottom, width: textW, height: subH)
            titleLabel.frame = NSRect(x: x, y: textBottom + subH + 1.5, width: textW, height: titleH)
            x += textW + spacing

            let badgeY = round((pillH - badgeH) / 2.0)
            revealBadgeView.frame = NSRect(x: x, y: badgeY, width: badgeW, height: badgeH)
            revealBadgeView.layer?.cornerRadius = badgeH / 2.0
            revealBadgeIcon.frame = NSRect(
                x: 9,
                y: round((badgeH - badgeIconSize) / 2.0),
                width: badgeIconSize,
                height: badgeIconSize
            )
            revealBadgeLabel.frame = NSRect(
                x: 9 + badgeIconSize + 4,
                y: round((badgeH - badgeTextSize.height) / 2.0),
                width: badgeTextSize.width,
                height: badgeTextSize.height
            )
            x += badgeW + spacing

            closeButton.frame = NSRect(x: x, y: round((pillH - closeSize) / 2.0), width: closeSize, height: closeSize)

            CATransaction.commit()
        } else {
            let iconSize: CGFloat = 16
            let spacing: CGFloat = 8
            let fixedChromeW = horizontalPad * 2 + iconSize + spacing
            let maxTextW = max(100, maxPillW - fixedChromeW)

            let titleSize = measuredLabelSize(titleLabel, maxWidth: maxTextW)
            let textW = titleSize.width
            let textH = titleSize.height

            let contentH = max(iconSize, textH)
            let pillW = ceil(fixedChromeW + textW)
            let pillH = ceil(contentH + verticalPad * 2)

            let pillX = round((hostW - pillW) / 2.0)
            let pillY = round(hostH - 18.0 - pillH)

            CATransaction.begin()
            CATransaction.setDisableActions(true)

            pillShadowView.frame = NSRect(x: pillX, y: pillY, width: pillW, height: pillH)
            materialView.frame = pillShadowView.bounds
            materialView.layer?.cornerRadius = pillH / 2.0
            pillShadowView.layer?.shadowPath = CGPath(
                roundedRect: pillShadowView.bounds,
                cornerWidth: pillH / 2.0,
                cornerHeight: pillH / 2.0,
                transform: nil
            )

            var x = horizontalPad
            iconView.frame = NSRect(x: x, y: round((pillH - iconSize) / 2.0), width: iconSize, height: iconSize)
            x += iconSize + spacing
            titleLabel.frame = NSRect(x: x, y: round((pillH - textH) / 2.0), width: textW, height: textH)

            CATransaction.commit()
        }

        window?.invalidateCursorRects(for: pillShadowView)
    }
}

/// Interactive pill container that triggers click-to-dismiss (or Reveal in Finder) on left click
/// while allowing nested `NSButton` controls (like the close button) to handle their own clicks first.
private final class ToastPillContainerView: NSView {
    var onPrimaryClick: (() -> Void)?
    weak var closeButtonRef: NSButton?
    private var mouseDownInside: Bool = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if let closeBtn = closeButtonRef, !closeBtn.isHidden, let closeParent = closeBtn.superview {
            let ptInCloseParent = convert(local, to: closeParent)
            if let hit = closeBtn.hitTest(ptInCloseParent) {
                return hit
            }
        }
        return self
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        mouseDownInside = bounds.contains(local)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let shouldFire = mouseDownInside && bounds.contains(local)
        mouseDownInside = false
        if shouldFire {
            onPrimaryClick?()
        }
    }
}
