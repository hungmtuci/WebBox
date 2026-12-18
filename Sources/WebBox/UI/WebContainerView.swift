import SwiftUI
import AppKit
import WebKit

/// Hosts persistent WebBoxWKWebView instances inside a single AppKit container so switching between
/// accounts or in-app tabs happens in 0ms via visibility toggling without triggering repeated
/// addSubview/removeFromSuperview KVO dependency registrations.
struct HostedWebViewContainer: NSViewRepresentable {
    let webView: WebBoxWKWebView?

    func makeNSView(context: Context) -> WebHostWrapperNSView {
        let host = WebHostWrapperNSView()
        host.attach(webView: webView)
        return host
    }

    func updateNSView(_ nsView: WebHostWrapperNSView, context: Context) {
        nsView.attach(webView: webView)
    }
}

final class WebHostWrapperNSView: NSView {
    private weak var currentWebView: WebBoxWKWebView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let active = currentWebView, !active.isHidden else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return active.hitTest(local)
    }

    private func parkOffscreen(_ view: NSView, fallbackSize: NSSize) {
        let keptW = max(400, view.frame.width >= 1 ? view.frame.width : fallbackSize.width)
        let keptH = max(400, view.frame.height >= 1 ? view.frame.height : fallbackSize.height)
        let offX = -max(10_000, keptW + 2_000)
        let offY = -max(10_000, keptH + 2_000)
        let offscreen = NSRect(x: offX, y: offY, width: keptW, height: keptH)
        if view.frame != offscreen {
            view.frame = offscreen
        }
    }

    override func layout() {
        super.layout()
        let b = bounds
        guard b.width >= 1 && b.height >= 1 else { return }
        for sub in subviews {
            if sub === currentWebView && !sub.isHidden {
                if sub.frame != b {
                    sub.frame = b
                }
            } else {
                if !sub.isHidden {
                    sub.isHidden = true
                }
                parkOffscreen(sub, fallbackSize: b.size)
            }
        }
    }

    func attach(webView: WebBoxWKWebView?) {
        let b = bounds
        let hasValidBounds = (b.width >= 1 && b.height >= 1)

        guard let webView else {
            var didChange = (currentWebView != nil)
            for sub in subviews {
                if !sub.isHidden {
                    sub.isHidden = true
                    didChange = true
                }
                parkOffscreen(sub, fallbackSize: hasValidBounds ? b.size : NSSize(width: 800, height: 600))
            }
            if didChange {
                currentWebView = nil
                #if DEBUG
                DragDiagnostics.logAttach(host: self, webView: nil, reason: "clear")
                DragDiagnostics.dumpRegisteredDragViews(in: window, tag: "attach_clear")
                #endif
            }
            return
        }

        if currentWebView === webView && webView.superview === self && !webView.isHidden {
            if hasValidBounds && webView.frame != b {
                webView.frame = b
            }
            for sub in subviews where sub !== webView {
                if !sub.isHidden { sub.isHidden = true }
                parkOffscreen(sub, fallbackSize: hasValidBounds ? b.size : NSSize(width: 800, height: 600))
            }
            webView.ensureDragRegistrationIfNeeded()
            return
        }

        // Hide and park all inactive sibling web views off-screen so AppKit CoreDrag never
        // routes file drops to a hidden higher-z-order WKWebView, while avoiding addSubview/
        // removeFromSuperview churn that causes NSKeyValueDependency KVO growth.
        for sub in subviews where sub !== webView {
            if !sub.isHidden {
                sub.isHidden = true
            }
            parkOffscreen(sub, fallbackSize: hasValidBounds ? b.size : NSSize(width: 800, height: 600))
        }

        let didReparent = (webView.superview !== self)
        if didReparent {
            webView.removeFromSuperview()
            webView.translatesAutoresizingMaskIntoConstraints = true
            webView.autoresizingMask = []
            if hasValidBounds {
                webView.frame = b
            } else {
                let w = webView.frame.width >= 1 ? webView.frame.width : 0
                let h = webView.frame.height >= 1 ? webView.frame.height : 0
                webView.frame = NSRect(x: 0, y: 0, width: w, height: h)
            }
            addSubview(webView)
        } else {
            if !webView.translatesAutoresizingMaskIntoConstraints {
                webView.translatesAutoresizingMaskIntoConstraints = true
            }
            webView.autoresizingMask = []
            if hasValidBounds && webView.frame != b {
                webView.frame = b
            }
        }

        if !hasValidBounds {
            needsLayout = true
        }

        if webView.isHidden {
            webView.isHidden = false
        }
        currentWebView = webView
        webView.ensureDragRegistrationIfNeeded()

        #if DEBUG
        DragDiagnostics.logAttach(host: self, webView: webView, reason: didReparent ? "addSubview" : "unhide")
        DragDiagnostics.dumpRegisteredDragViews(in: window, tag: didReparent ? "attach_add" : "attach_unhide")
        #endif
    }
}

/// Keeps an NSHostingView permanently mounted inside an AppKit container and toggles `isHidden`
/// instead of letting SwiftUI cull/recreate `_NSGraphicsView` subviews via `.opacity(0)` or zero frames.
struct PersistentHostingContainer<Content: View>: NSViewRepresentable {
    let isVisible: Bool
    let minRetainedSize: NSSize
    let content: () -> Content

    init(
        isVisible: Bool,
        minRetainedSize: NSSize = NSSize(width: 240, height: 400),
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isVisible = isVisible
        self.minRetainedSize = minRetainedSize
        self.content = content
    }

    func makeNSView(context: Context) -> PersistentHostNSView<Content> {
        let host = PersistentHostNSView(
            rootView: content(),
            minRetainedSize: minRetainedSize,
            initiallyVisible: isVisible
        )
        return host
    }

    func updateNSView(_ nsView: PersistentHostNSView<Content>, context: Context) {
        nsView.setPaneVisible(isVisible)
    }
}

/// NSHostingView subclass that strictly ignores hit-testing when hidden (macOS 26/27 NSHostingView
/// does not always check `isHidden` in its overridden `hitTest(_:)`, allowing hidden overlays to
/// swallow clicks and drag events meant for underlying WKWebViews).
final class HideableHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return super.hitTest(point)
    }

    #if DEBUG
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = super.draggingEntered(sender)
        DragDiagnostics.mirrorStderr("HOSTING_DRAG_ENTERED cls=\(type(of: self)) isHidden=\(isHidden) hiddenAnc=\(isHiddenOrHasHiddenAncestor) regTypes=\(registeredDraggedTypes.count) op=\(op.rawValue) frame=\(NSStringFromRect(frame))")
        return op
    }
    #endif
}

final class PersistentHostNSView<Content: View>: NSView {
    let hostingView: HideableHostingView<Content>
    private let minRetainedSize: NSSize
    private var paneVisible: Bool

    init(rootView: Content, minRetainedSize: NSSize, initiallyVisible: Bool) {
        self.hostingView = HideableHostingView(rootView: rootView)
        self.minRetainedSize = minRetainedSize
        self.paneVisible = initiallyVisible
        super.init(frame: NSRect(origin: .zero, size: minRetainedSize))
        wantsLayer = true
        isHidden = !initiallyVisible
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.frame = initiallyVisible
            ? NSRect(origin: .zero, size: minRetainedSize)
            : NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: minRetainedSize)
        hostingView.isHidden = !initiallyVisible
        addSubview(hostingView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard paneVisible && !isHidden else { return nil }
        return super.hitTest(point)
    }

    func setPaneVisible(_ visible: Bool) {
        guard paneVisible != visible else { return }
        paneVisible = visible
        isHidden = !visible
        hostingView.isHidden = !visible
        if visible {
            needsLayout = true
            layoutSubtreeIfNeeded()
        } else {
            let keptSize = NSSize(
                width: max(minRetainedSize.width, hostingView.frame.width),
                height: max(minRetainedSize.height, hostingView.frame.height)
            )
            hostingView.frame = NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: keptSize)
        }
    }

    override func layout() {
        super.layout()
        guard paneVisible else { return }
        let b = bounds
        if b.width >= 1 && b.height >= 1 {
            if hostingView.frame != b {
                hostingView.frame = b
            }
        }
    }
}

/// Pure CALayer-backed progress bar that never adds/removes NSView subviews or wakes CVDisplayLink.
struct NativeProgressBarView: NSViewRepresentable {
    let isVisible: Bool
    let progress: Double
    let accentHex: String
    let height: CGFloat

    func makeNSView(context: Context) -> NativeProgressBarNSView {
        let view = NativeProgressBarNSView()
        view.update(isVisible: isVisible, progress: progress, accentHex: accentHex, height: height)
        return view
    }

    func updateNSView(_ nsView: NativeProgressBarNSView, context: Context) {
        nsView.update(isVisible: isVisible, progress: progress, accentHex: accentHex, height: height)
    }
}

final class NativeProgressBarNSView: NSView {
    private let barLayer = CAGradientLayer()
    private var currentProgress: Double = 0
    private var currentAccentHex: String = ""
    private var currentHeight: CGFloat = 2.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        barLayer.startPoint = CGPoint(x: 0, y: 0.5)
        barLayer.endPoint = CGPoint(x: 1, y: 0.5)
        barLayer.isHidden = true
        layer?.addSublayer(barLayer)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(isVisible: Bool, progress: Double, accentHex: String, height: CGFloat) {
        let clamped = min(1.0, max(0.0, progress))
        if isHidden == isVisible {
            isHidden = !isVisible
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barLayer.isHidden = !isVisible
        if currentAccentHex != accentHex {
            currentAccentHex = accentHex
            let primary = NSColor(Color(hex: accentHex)).cgColor
            barLayer.colors = [primary, NSColor.systemCyan.cgColor]
        }
        currentProgress = clamped
        currentHeight = height
        if isVisible {
            updateBarFrame()
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateBarFrame()
        CATransaction.commit()
    }

    private func updateBarFrame() {
        let w = bounds.width
        let barW = w > 0 ? max(24, w * CGFloat(currentProgress)) : 0
        barLayer.frame = CGRect(x: 0, y: 0, width: barW, height: currentHeight)
    }
}

/// Layer-backed selection pill that updates its backgroundColor in place without SwiftUI view churn.
struct SelectionHighlightBackground: NSViewRepresentable {
    let isActive: Bool
    let cornerRadius: CGFloat
    let activeAlpha: CGFloat

    func makeNSView(context: Context) -> SelectionHighlightNSView {
        let view = SelectionHighlightNSView()
        view.update(isActive: isActive, cornerRadius: cornerRadius, activeAlpha: activeAlpha)
        return view
    }

    func updateNSView(_ nsView: SelectionHighlightNSView, context: Context) {
        nsView.update(isActive: isActive, cornerRadius: cornerRadius, activeAlpha: activeAlpha)
    }
}

final class SelectionHighlightNSView: NSView {
    private var lastActive: Bool?
    private var lastRadius: CGFloat = -1
    private var lastAlpha: CGFloat = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(isActive: Bool, cornerRadius: CGFloat, activeAlpha: CGFloat) {
        guard lastActive != isActive || lastRadius != cornerRadius || lastAlpha != activeAlpha else { return }
        lastActive = isActive
        lastRadius = cornerRadius
        lastAlpha = activeAlpha
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = cornerRadius
        layer?.backgroundColor = isActive
            ? NSColor.controlAccentColor.withAlphaComponent(activeAlpha).cgColor
            : NSColor.clear.cgColor
        CATransaction.commit()
    }
}

/// Layer-backed left indicator bar for compact rail cells (zero addSubview on selection change).
struct CompactActiveIndicatorView: NSViewRepresentable {
    let isActive: Bool
    let isSplitSecondary: Bool

    func makeNSView(context: Context) -> CompactActiveIndicatorNSView {
        let view = CompactActiveIndicatorNSView()
        view.update(isActive: isActive, isSplitSecondary: isSplitSecondary)
        return view
    }

    func updateNSView(_ nsView: CompactActiveIndicatorNSView, context: Context) {
        nsView.update(isActive: isActive, isSplitSecondary: isSplitSecondary)
    }
}

final class CompactActiveIndicatorNSView: NSView {
    private let pillLayer = CALayer()
    private var lastActive: Bool?
    private var lastSplit: Bool?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(pillLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(isActive: Bool, isSplitSecondary: Bool) {
        guard lastActive != isActive || lastSplit != isSplitSecondary else { return }
        lastActive = isActive
        lastSplit = isSplitSecondary
        let visible = isActive || isSplitSecondary
        if isHidden == visible {
            isHidden = !visible
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.isHidden = !visible
        if visible {
            pillLayer.backgroundColor = isActive
                ? NSColor.controlAccentColor.cgColor
                : NSColor.systemBlue.withAlphaComponent(0.65).cgColor
            updatePillFrame()
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updatePillFrame()
        CATransaction.commit()
    }

    private func updatePillFrame() {
        let isActive = lastActive ?? false
        let w: CGFloat = isActive ? 3.5 : 3.0
        let h: CGFloat = isActive ? 22.0 : 14.0
        let y = (bounds.height - h) / 2.0
        pillLayer.frame = CGRect(x: 2, y: y, width: w, height: h)
        pillLayer.cornerRadius = w / 2.0
    }
}

/// Complete pane for one WebAppInstance (handles Active WebView, Hibernated state, and Detached Window state).
struct InstanceWebPaneView: View {
    let instance: WebAppInstance
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let runtime = sessionManager.runtime(for: instance.id)
        let isInteractiveWebViewVisible = !runtime.isDetachedInWindow && !runtime.isHibernated

        ZStack(alignment: .top) {
            HostedWebViewContainer(
                webView: isInteractiveWebViewVisible ? sessionManager.webView(for: instance) : nil
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(isInteractiveWebViewVisible)

            if runtime.isDetachedInWindow {
                detachedPlaceholderView
            } else if runtime.isHibernated {
                hibernatedPlaceholderView
            }

            WebPaneLoadingBarView(
                accentHex: instance.accentHex,
                runtime: runtime,
                isAllowedToShow: isInteractiveWebViewVisible
            )
            .allowsHitTesting(false)
        }
    }

    private var hibernatedPlaceholderView: some View {
        VStack(spacing: 16) {
            AppInstanceAvatarView(instance: instance, size: 72)
                .opacity(0.85)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundStyle(.indigo)
                    Text(L10n.hibernatingTitle(instance.displayTitle))
                        .font(.title3.weight(.semibold))
                }
                Text(L10n.hibernatingDesc)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            Button {
                sessionManager.wakeInstance(instance)
            } label: {
                Label(L10n.hibernatingWake, systemImage: "bolt.fill")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: instance.accentHex))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private var detachedPlaceholderView: some View {
        VStack(spacing: 16) {
            AppInstanceAvatarView(instance: instance, size: 68)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "macwindow.on.rectangle")
                        .foregroundStyle(.blue)
                    Text(L10n.detachedTitle(instance.displayTitle))
                        .font(.title3.weight(.semibold))
                }
                Text(L10n.detachedDesc)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 12) {
                Button {
                    sessionManager.focusDetachedWindow(instanceID: instance.id)
                } label: {
                    Label(L10n.detachedSwitchTo, systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    sessionManager.reattachWindowToWorkspace(instanceID: instance.id)
                } label: {
                    Label(L10n.detachedBringBack, systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

private struct WebPaneLoadingBarView: View {
    let accentHex: String
    let runtime: InstanceRuntimeModel
    let isAllowedToShow: Bool

    var body: some View {
        let isVisible = isAllowedToShow && runtime.isLoading
        let progress = isVisible ? max(0.08, runtime.estimatedProgress) : 0.0

        NativeProgressBarView(
            isVisible: isVisible,
            progress: progress,
            accentHex: accentHex,
            height: 2.5
        )
        .frame(height: 2.5)
    }
}
