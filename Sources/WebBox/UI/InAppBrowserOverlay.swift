import SwiftUI
import AppKit

struct InAppBrowserPaneView: View {
    @ObservedObject var store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared

    private var tabs: [InAppBrowserTab] {
        store.visibleInAppTabs
    }

    private var currentTab: InAppBrowserTab? {
        store.activeInAppTab
    }

    var body: some View {
        let activeTab = currentTab
        let activeWebView = activeTab.map { sessionManager.inAppWebView(for: $0) }

        VStack(spacing: 0) {
            // 1. Multi-tab strip (pooled AppKit tab pills: zero addSubview / _FocusRingView churn)
            tabStripBar

            Divider()

            // 2. Navigation & External Handoff Toolbar (always structurally mounted at full size;
            //    enclosing PersistentHostingContainer toggles AppKit isHidden cleanly when pane closes)
            InAppNavigationToolbarView(tab: activeTab)

            Divider()

            // 3. Hosted WebView + CALayer loading bar (zero subview teardown on open/close)
            ZStack(alignment: .top) {
                HostedWebViewContainer(webView: activeWebView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                InAppTabLoadingBarView(tab: activeTab)
                    .allowsHitTesting(false)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var tabStripBar: some View {
        let selectedTabID = currentTab?.id
        let snapshots = tabs.map { tab -> InAppTabStripSnapshot in
            let rt = sessionManager.runtime(forTab: tab)
            return InAppTabStripSnapshot(
                id: tab.id,
                title: rt.title,
                isLoading: rt.isLoading,
                isSelected: tab.id == selectedTabID
            )
        }
        return HStack(spacing: 6) {
            Image(systemName: "globe.asia.australia.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.blue)
                .padding(.leading, 8)

            PooledInAppTabStripView(
                tabs: snapshots,
                newTabTooltip: L10n.inAppNewTabTooltip,
                onSelect: { tabID in
                    store.activeInAppTabID = tabID
                },
                onClose: { tabID in
                    store.closeInAppTab(tabID)
                },
                onNewTab: {
                    if let activeID = store.activeInstanceID,
                       let google = URL(string: "https://www.google.com") {
                        store.openLinkInAppBrowser(google, for: activeID)
                    }
                }
            )
            .frame(height: 34)
            .frame(maxWidth: .infinity)

            // Layout toggle: Split View vs Full View
            Button {
                let next: InAppBrowserLayoutMode = store.preferences.inAppBrowserLayout == .splitRight
                    ? .fullOverlay
                    : .splitRight
                store.preferences.inAppBrowserLayout = next
                store.save()
            } label: {
                Image(systemName: store.preferences.inAppBrowserLayout == .splitRight ? "arrow.up.left.and.arrow.down.right" : "rectangle.split.2x1")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(store.preferences.inAppBrowserLayout == .splitRight ? L10n.inAppExpandFullTooltip : L10n.inAppSplitRightTooltip)

            // Hide / Minimize In-App Browser (keeps tabs alive!)
            Button {
                store.isInAppBrowserVisible = false
            } label: {
                Image(systemName: "chevron.right.2")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L10n.inAppMinimizeTooltip)

            // Close all tabs
            Button {
                store.closeAllInAppTabsForActiveInstance()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
            .help(L10n.inAppCloseAllTabsTooltip)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }
}

// MARK: - Pooled AppKit Tab Strip (Reuses NSView Pills — Zero addSubview / KVO Growth)

private struct InAppTabStripSnapshot: Equatable {
    let id: UUID
    let title: String
    let isLoading: Bool
    let isSelected: Bool
}

private struct PooledInAppTabStripView: NSViewRepresentable {
    let tabs: [InAppTabStripSnapshot]
    let newTabTooltip: String
    let onSelect: (UUID) -> Void
    let onClose: (UUID) -> Void
    let onNewTab: () -> Void

    func makeNSView(context: Context) -> PooledInAppTabStripNSView {
        let strip = PooledInAppTabStripNSView()
        strip.onSelect = onSelect
        strip.onClose = onClose
        strip.onNewTab = onNewTab
        strip.update(tabs: tabs, newTabTooltip: newTabTooltip)
        return strip
    }

    func updateNSView(_ nsView: PooledInAppTabStripNSView, context: Context) {
        nsView.onSelect = onSelect
        nsView.onClose = onClose
        nsView.onNewTab = onNewTab
        nsView.update(tabs: tabs, newTabTooltip: newTabTooltip)
    }
}

private final class FlippedTabDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class PooledInAppTabStripNSView: NSView {
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onNewTab: (() -> Void)?

    private let scrollView = NSScrollView()
    private let documentView = FlippedTabDocumentView()
    private let plusButton = NSButton()
    private var pillPool: [InAppTabPillNSView] = []
    private var currentTabs: [InAppTabStripSnapshot] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .noBorder
        scrollView.documentView = documentView
        scrollView.translatesAutoresizingMaskIntoConstraints = true
        addSubview(scrollView)

        plusButton.isBordered = false
        plusButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        plusButton.contentTintColor = .secondaryLabelColor
        plusButton.target = self
        plusButton.action = #selector(handleNewTab)
        plusButton.focusRingType = .none
        documentView.addSubview(plusButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleNewTab() {
        onNewTab?()
    }

    func update(tabs: [InAppTabStripSnapshot], newTabTooltip: String) {
        if plusButton.toolTip != newTabTooltip {
            plusButton.toolTip = newTabTooltip
        }
        guard currentTabs != tabs else { return }
        currentTabs = tabs

        while pillPool.count < tabs.count {
            let pill = InAppTabPillNSView()
            pill.onSelect = { [weak self] id in self?.onSelect?(id) }
            pill.onClose = { [weak self] id in self?.onClose?(id) }
            documentView.addSubview(pill)
            pillPool.append(pill)
        }

        for (index, pill) in pillPool.enumerated() {
            if index < tabs.count {
                pill.configure(with: tabs[index])
                if pill.isHidden { pill.isHidden = false }
            } else if !pill.isHidden {
                pill.isHidden = true
            }
        }
        layoutPills()
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        layoutPills()
    }

    private func layoutPills() {
        let stripHeight = max(34, bounds.height)
        let pillHeight: CGFloat = 26
        let pillY = floor((stripHeight - pillHeight) / 2.0)
        var x: CGFloat = 2

        for index in 0..<currentTabs.count {
            let pill = pillPool[index]
            let w = pill.preferredWidth
            pill.frame = NSRect(x: x, y: pillY, width: w, height: pillHeight)
            x += w + 4
        }

        let plusSize: CGFloat = 24
        plusButton.frame = NSRect(x: x + 2, y: floor((stripHeight - plusSize) / 2.0), width: plusSize, height: plusSize)
        let totalWidth = max(bounds.width, x + plusSize + 8)
        documentView.frame = NSRect(x: 0, y: 0, width: totalWidth, height: stripHeight)
    }
}

private final class InAppTabPillNSView: NSView {
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?

    private var tabID: UUID?
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private var lastSnapshot: InAppTabStripSnapshot?

    private static let docIcon = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
    private static let loadingIcon = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
    private static let closeIcon = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))

    var preferredWidth: CGFloat {
        let textW = min(165, max(44, ceil(titleField.attributedStringValue.size().width) + 2))
        return 10 + 12 + 6 + textW + 6 + 16 + 8
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1

        iconView.imageScaling = .scaleProportionallyDown
        iconView.unregisterDraggedTypes()
        addSubview(iconView)

        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.cell?.truncatesLastVisibleLine = true
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.drawsBackground = false
        titleField.isBezeled = false
        addSubview(titleField)

        closeButton.isBordered = false
        closeButton.image = Self.closeIcon
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(handleClose)
        closeButton.focusRingType = .none
        addSubview(closeButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func configure(with snapshot: InAppTabStripSnapshot) {
        tabID = snapshot.id
        guard lastSnapshot != snapshot else { return }
        lastSnapshot = snapshot

        iconView.image = snapshot.isLoading ? Self.loadingIcon : Self.docIcon
        iconView.contentTintColor = snapshot.isLoading ? .controlAccentColor : .secondaryLabelColor

        titleField.stringValue = snapshot.title
        titleField.font = NSFont.systemFont(ofSize: 11, weight: snapshot.isSelected ? .semibold : .regular)
        titleField.textColor = .labelColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = snapshot.isSelected
            ? NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
            : NSColor.labelColor.withAlphaComponent(0.04).cgColor
        layer?.borderColor = snapshot.isSelected
            ? NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor
            : NSColor.clear.cgColor
        CATransaction.commit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        iconView.frame = NSRect(x: 10, y: floor((h - 12) / 2.0), width: 12, height: 12)
        let closeSize: CGFloat = 16
        let closeX = bounds.width - closeSize - 8
        closeButton.frame = NSRect(x: closeX, y: floor((h - closeSize) / 2.0), width: closeSize, height: closeSize)
        let titleX: CGFloat = 28
        let titleW = max(10, closeX - titleX - 6)
        titleField.frame = NSRect(x: titleX, y: floor((h - 15) / 2.0), width: titleW, height: 15)
    }

    override func mouseDown(with event: NSEvent) {
        if let id = tabID {
            onSelect?(id)
        }
    }

    @objc private func handleClose() {
        if let id = tabID {
            onClose?(id)
        }
    }
}

@MainActor
@Observable
private final class InAppAddressBarModel {
    static let shared = InAppAddressBarModel()
    var text: String = ""
    @ObservationIgnored var activeTabID: UUID?
}

private struct InAppNavigationToolbarView: View {
    let tab: InAppBrowserTab?
    private let store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared
    private let addressBar = InAppAddressBarModel.shared

    @FocusState private var isAddressFieldFocused: Bool

    private var addressTextBinding: Binding<String> {
        Binding(
            get: { addressBar.text },
            set: { addressBar.text = $0 }
        )
    }

    var body: some View {
        let runtime = tab.map { sessionManager.runtime(forTab: $0) }
        let currentURL = runtime?.url
        let canGoBack = runtime?.canGoBack ?? false
        let canGoForward = runtime?.canGoForward ?? false
        let hasTab = tab != nil
        let hasURL = currentURL != nil
        let isHTTPS = currentURL?.scheme == "https"

        HStack(spacing: 6) {
            Button {
                if let tab, canGoBack {
                    sessionManager.goBackInAppTab(tabID: tab.id)
                }
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .opacity(canGoBack ? 1.0 : 0.38)

            Button {
                if let tab, canGoForward {
                    sessionManager.goForwardInAppTab(tabID: tab.id)
                }
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .opacity(canGoForward ? 1.0 : 0.38)

            Button {
                if let tab {
                    sessionManager.reloadInAppTab(tabID: tab.id)
                }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .opacity(hasTab ? 1.0 : 0.38)

            // Address / Search Field
            HStack(spacing: 6) {
                ZStack {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .opacity(isHTTPS ? 1 : 0.0001)
                    Image(systemName: "globe")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .opacity(isHTTPS ? 0.0001 : 1)
                }
                .frame(width: 12, height: 12)

                TextField(L10n.inAppAddressPlaceholder, text: addressTextBinding)
                    .focused($isAddressFieldFocused)
                    .textFieldStyle(.plain)
                    .font(.system(.caption, design: .monospaced))
                    .onSubmit {
                        submitAddressBar()
                    }

                Button {
                    guard let currentURL else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(currentURL.absoluteString, forType: .string)
                    store.showToast(L10n.inAppCopiedURL)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(hasURL ? 1.0 : 0.38)
                .help(L10n.inAppCopyURLTooltip)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )

            // Prominent 1-Click Handoff to External Browser + Browser Picker Menu!
            Menu {
                let defaultName = LinkRouter.defaultSystemBrowserName()
                Button {
                    guard let tab, let currentURL else { return }
                    let pref = store.instance(for: tab.ownerInstanceID)?.preferredExternalBrowserBundleID
                    LinkRouter.openInExternalBrowser(currentURL, preferredBrowserBundleID: pref)
                } label: {
                    Label(L10n.inAppOpenExternalDefault(defaultName), systemImage: "safari")
                }

                let browsers = LinkRouter.installedExternalBrowsers()
                if !browsers.isEmpty {
                    Divider()
                    ForEach(browsers) { browser in
                        Button {
                            guard let currentURL else { return }
                            LinkRouter.openInExternalBrowser(currentURL, preferredBrowserBundleID: browser.bundleIdentifier)
                        } label: {
                            Text(L10n.inAppOpenWithBrowser(browser.name))
                        }
                    }
                }
            } label: {
                Label(L10n.inAppOpenExternal, systemImage: "arrow.up.right.square.fill")
                    .font(.caption.weight(.semibold))
            } primaryAction: {
                guard let tab, let currentURL else { return }
                let pref = store.instance(for: tab.ownerInstanceID)?.preferredExternalBrowserBundleID
                LinkRouter.openInExternalBrowser(currentURL, preferredBrowserBundleID: pref)
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .opacity(hasURL ? 1.0 : 0.38)
            .help(L10n.inAppOpenExternalHelp)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .onAppear {
            syncAddressBar(tab: tab, currentURL: currentURL)
        }
        .onChange(of: tab?.id) { _, _ in
            isAddressFieldFocused = false
            let nextURL = tab.map { sessionManager.runtime(forTab: $0).url }
            addressBar.activeTabID = tab?.id
            addressBar.text = nextURL?.absoluteString ?? ""
        }
        .onChange(of: currentURL) { _, newURL in
            if !isAddressFieldFocused {
                addressBar.activeTabID = tab?.id
                addressBar.text = newURL?.absoluteString ?? ""
            }
        }
    }

    private func syncAddressBar(tab: InAppBrowserTab?, currentURL: URL?) {
        let targetText = currentURL?.absoluteString ?? ""
        if addressBar.activeTabID != tab?.id {
            addressBar.activeTabID = tab?.id
            addressBar.text = targetText
        } else if !isAddressFieldFocused && addressBar.text != targetText {
            addressBar.text = targetText
        }
    }

    private func submitAddressBar() {
        guard let tab else { return }
        let raw = addressBar.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        let targetURL: URL?
        if raw.contains(" ") || (!raw.contains(".") && !raw.contains("://")) {
            let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? raw
            targetURL = URL(string: "https://www.google.com/search?q=\(encoded)")
        } else {
            targetURL = LinkRouter.normalizeUserEnteredURL(raw)
        }

        if let url = targetURL {
            isAddressFieldFocused = false
            addressBar.activeTabID = tab.id
            addressBar.text = url.absoluteString
            sessionManager.navigateInAppTab(tabID: tab.id, to: url)
        }
    }
}

private struct InAppTabLoadingBarView: View {
    let tab: InAppBrowserTab?
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let runtime = tab.map { sessionManager.runtime(forTab: $0) }
        let isLoading = runtime?.isLoading ?? false
        let progress = isLoading ? max(0.08, runtime?.estimatedProgress ?? 0.1) : 0.0

        NativeProgressBarView(
            isVisible: isLoading,
            progress: progress,
            accentHex: "#007AFF",
            height: 2.5
        )
        .frame(height: 2.5)
    }
}
