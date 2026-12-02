import SwiftUI
import AppKit

/// Authentic macOS Sidebar Vibrancy background for the unified Sidebar & Compact Icon Rail.
private struct SidebarVibrancyBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != .sidebar {
            nsView.material = .sidebar
        }
        if nsView.blendingMode != .behindWindow {
            nsView.blendingMode = .behindWindow
        }
    }
}

@MainActor
@Observable
final class WorkspaceLayoutModel {
    static let shared = WorkspaceLayoutModel()
    var expandedSidebarWidth: CGFloat = 236
    @ObservationIgnored var sidebarDragStartWidth: CGFloat? = nil
    var inAppBrowserSplitWidth: CGFloat = 460
    @ObservationIgnored var inAppDragStartWidth: CGFloat? = nil
    var secondarySplitFraction: CGFloat = 0.5
    @ObservationIgnored var secondaryDragStartFraction: CGFloat? = nil
    var isMainWindowVisible: Bool = true
}

struct MainWorkspaceView: View {
    @ObservedObject var store = WorkspaceStore.shared
    @ObservedObject var updater = UpdateCheckerService.shared
    private let layout = WorkspaceLayoutModel.shared

    private var isExpandedSidebarVisible: Bool {
        store.preferences.isSidebarVisible && !store.preferences.isSidebarCompact
    }

    private var isCompactSidebarVisible: Bool {
        store.preferences.isSidebarVisible && store.preferences.isSidebarCompact
    }

    private var effectiveSidebarWidth: CGFloat {
        guard store.preferences.isSidebarVisible else { return 0 }
        return store.preferences.isSidebarCompact ? 64 : layout.expandedSidebarWidth
    }

    var body: some View {
        ZStack {
            if store.isStandaloneMode {
                WorkspaceDetailPaneView()
            } else {
                HStack(spacing: 0) {
                    // Single persistent sidebar host: switches instantaneously between Expanded (236pt),
                    // Compact Icon Rail (64pt), and Hidden (0pt) via AppKit NSView.isHidden so SwiftUI
                    // never culls/recreates _NSGraphicsView subviews or leaks KVO dependency contexts.
                    ZStack(alignment: .leading) {
                        PersistentHostingContainer(
                            isVisible: isExpandedSidebarVisible,
                            minRetainedSize: NSSize(width: 236, height: 400)
                        ) {
                            ExpandedSidebarColumnView()
                        }
                        .frame(width: layout.expandedSidebarWidth)
                        .allowsHitTesting(isExpandedSidebarVisible)
                        .accessibilityHidden(!isExpandedSidebarVisible)

                        PersistentHostingContainer(
                            isVisible: isCompactSidebarVisible,
                            minRetainedSize: NSSize(width: 64, height: 400)
                        ) {
                            CompactIconRailView()
                        }
                        .frame(width: 64)
                        .allowsHitTesting(isCompactSidebarVisible)
                        .accessibilityHidden(!isCompactSidebarVisible)
                    }
                    .frame(width: effectiveSidebarWidth, alignment: .leading)
                    .clipped()
                    .background(SidebarVibrancyBackground())
                    .allowsHitTesting(store.preferences.isSidebarVisible)

                    sidebarResizeDivider

                    WorkspaceDetailPaneView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            // Smart Link Choice Popup ("Ask Every Time" mode)
            if let prompt = store.pendingLinkPrompt {
                LinkChoiceOverlayCard(prompt: prompt)
                    .zIndex(20)
            }

            // GitHub Self-Update Dialog Overlay
            if updater.showUpdatePromptDialog {
                GitHubUpdateOverlayCard()
                    .zIndex(25)
            }

            // Native macOS Floating Toast Banner (Interactive click-to-reveal-in-Finder for completed downloads!)
            if let toast = store.activeToast {
                VStack {
                    Spacer()
                    toastBannerView(for: toast)
                        .padding(.bottom, 18)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(30)
            }
        }
        .sheet(isPresented: $store.isCatalogPresented) {
            CatalogSheetView()
        }
        .sheet(item: $store.editingInstance) { target in
            InstanceSettingsSheetView(draft: target)
        }
        .sheet(isPresented: $store.isGlobalSettingsPresented) {
            GlobalSettingsSheetView()
        }
        .sheet(isPresented: $store.isDedicatedAppsManagerPresented) {
            DedicatedAppsManagerSheetView()
        }
    }

    private var sidebarResizeDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(store.preferences.isSidebarVisible ? 1 : 0.0001))
            .frame(width: store.preferences.isSidebarVisible ? 1 : 0)
            .overlay(
                Color.clear
                    .frame(width: isExpandedSidebarVisible ? 6 : 0)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering && isExpandedSidebarVisible {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                guard isExpandedSidebarVisible else { return }
                                if layout.sidebarDragStartWidth == nil {
                                    layout.sidebarDragStartWidth = layout.expandedSidebarWidth
                                }
                                let base = layout.sidebarDragStartWidth ?? layout.expandedSidebarWidth
                                layout.expandedSidebarWidth = min(300, max(208, base + value.translation.width))
                            }
                            .onEnded { _ in
                                layout.sidebarDragStartWidth = nil
                            }
                    )
            )
    }

    // MARK: - Interactive Toast Banner (Click Download Notification -> Reveal in Finder)

    @ViewBuilder
    private func toastBannerView(for toast: WorkspaceToast) -> some View {
        if let revealURL = toast.revealFileURL {
            HStack(spacing: 10) {
                Button {
                    store.revealFileInFinder(revealURL)
                    store.dismissToast()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.green)

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(toast.message)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Text(L10n.revealInFinderBannerHint)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 420, alignment: .leading)

                        HStack(spacing: 4) {
                            Image(systemName: "folder.fill")
                            Text(L10n.revealInFinder)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.accentColor.opacity(0.14))
                        )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.toastRevealTooltip)

                Button {
                    store.dismissToast()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.toastDismiss)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 1)
            )
        } else {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(toast.message)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
            )
        }
    }

}

// MARK: - Full Expanded Vibrancy Sidebar (Isolated Persistent NSHostingView)

private struct ExpandedSidebarColumnView: View {
    @ObservedObject var store = WorkspaceStore.shared
    private let layout = WorkspaceLayoutModel.shared

    private var isExpandedSidebarVisible: Bool {
        store.preferences.isSidebarVisible && !store.preferences.isSidebarCompact && layout.isMainWindowVisible
    }

    var body: some View {
        let visibleInstances = store.filteredInstances
        let activeID = store.activeInstance?.id
        let showLabels = store.preferences.showAccountLabelsInSidebar
        let splitSecondaryID = store.secondarySplitInstanceID

        VStack(spacing: 0) {
            sidebarSectionHeader
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(Array(visibleInstances.enumerated()), id: \.element.id) { idx, instance in
                        SidebarAccountRowView(
                            instance: instance,
                            shortcutIndex: idx,
                            isActive: activeID == instance.id,
                            showAccountLabel: showLabels,
                            isSplitSecondary: splitSecondaryID == instance.id
                        )
                        .draggable(instance.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let draggedIDStr = items.first,
                                  let draggedID = UUID(uuidString: draggedIDStr),
                                  let fromIdx = visibleInstances.firstIndex(where: { $0.id == draggedID }),
                                  fromIdx != idx else {
                                return false
                            }
                            let toOffset = fromIdx < idx ? idx + 1 : idx
                            store.moveInstances(from: IndexSet(integer: fromIdx), to: toOffset)
                            return true
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }

            sidebarBottomBar
        }
    }

    private var sidebarSectionHeader: some View {
        HStack(spacing: 6) {
            let currentSpace = store.spaces.first { $0.id == store.selectedSpaceID }
            Text(currentSpace?.name ?? L10n.accounts)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if !store.spaces.isEmpty {
                SidebarSpaceFilterMenu(iconOnly: true)
            }

            Button {
                store.setSidebarDisplayMode(.compactIcons)
            } label: {
                Image(systemName: "arrow.left.to.line")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(L10n.sidebarCollapseTooltip)
        }
        .textCase(nil)
    }

    private var sidebarBottomBar: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 8) {
                Button {
                    store.isCatalogPresented = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                        Text(L10n.addApp)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderless)
                .help(L10n.addAppTooltip)

                Spacer(minLength: 2)

                SidebarUpdateStatusControl(allowSpinner: isExpandedSidebarVisible)

                Button {
                    store.isDedicatedAppsManagerPresented = true
                } label: {
                    Image(systemName: "app.badge.checkmark")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .help(L10n.dedicatedAppTooltip)

                Button {
                    store.isGlobalSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .help(L10n.globalSettingsTooltip)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(.bar)
        }
    }
}

// MARK: - Compact Icon-Only Sidebar Rail (Isolated Persistent NSHostingView)

private struct CompactIconRailView: View {
    @ObservedObject var store = WorkspaceStore.shared
    private let layout = WorkspaceLayoutModel.shared

    private var isCompactSidebarVisible: Bool {
        store.preferences.isSidebarVisible && store.preferences.isSidebarCompact && layout.isMainWindowVisible
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Button {
                    store.setSidebarDisplayMode(.expanded)
                } label: {
                    Image(systemName: "arrow.right.to.line")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
                .help(L10n.sidebarExpandTooltip)

                if !store.spaces.isEmpty {
                    SidebarSpaceFilterMenu(iconOnly: false)
                        .padding(.bottom, 2)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 6)

            Divider()
                .padding(.horizontal, 10)

            ScrollView(.vertical, showsIndicators: false) {
                let activeID = store.activeInstance?.id
                let splitSecondaryID = store.secondarySplitInstanceID
                VStack(spacing: 8) {
                    ForEach(Array(store.filteredInstances.enumerated()), id: \.element.id) { index, instance in
                        CompactAccountIconCellView(
                            instance: instance,
                            index: index,
                            isActive: activeID == instance.id,
                            isSplitSecondary: splitSecondaryID == instance.id
                        )
                    }
                }
                .padding(.vertical, 10)
            }

            Divider()
                .padding(.horizontal, 10)

            VStack(spacing: 8) {
                Button {
                    store.isCatalogPresented = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 36, height: 30)
                }
                .buttonStyle(.plain)
                .help(L10n.newAppAccountTooltip)

                SidebarUpdateStatusControl(allowSpinner: isCompactSidebarVisible)

                Button {
                    store.isDedicatedAppsManagerPresented = true
                } label: {
                    Image(systemName: "app.badge.checkmark")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 26)
                }
                .buttonStyle(.plain)
                .help(L10n.newAppDedicatedTooltip)

                Button {
                    store.isGlobalSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 26)
                }
                .buttonStyle(.plain)
                .help(L10n.globalSettingsTooltip)
            }
            .padding(.vertical, 10)
        }
    }
}

private struct SidebarSpaceFilterMenu: View {
    let iconOnly: Bool
    @ObservedObject var store = WorkspaceStore.shared

    var body: some View {
        Menu {
            Button {
                store.selectedSpaceID = nil
                if let first = store.filteredInstances.first {
                    store.selectInstance(first.id)
                }
            } label: {
                HStack {
                    Label(L10n.allCount(store.instances.count), systemImage: "tray.full")
                    if store.selectedSpaceID == nil {
                        Image(systemName: "checkmark")
                    }
                }
            }

            Divider()

            ForEach(store.spaces) { sp in
                let count = store.instances.filter { $0.spaceID == sp.id }.count
                Button {
                    store.selectedSpaceID = sp.id
                    if let first = store.filteredInstances.first {
                        store.selectInstance(first.id)
                    }
                } label: {
                    HStack {
                        Label("\(sp.name) (\(count))", systemImage: sp.symbolName)
                        if store.selectedSpaceID == sp.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            Divider()

            Button {
                store.isGlobalSettingsPresented = true
            } label: {
                Label(L10n.manageSpaces, systemImage: "folder.badge.gearshape")
            }
        } label: {
            Image(systemName: store.selectedSpaceID == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(iconOnly ? .caption : .callout)
                .foregroundStyle(store.selectedSpaceID == nil ? Color.secondary : Color.accentColor)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L10n.filterBySpace)
    }
}

private struct SidebarUpdateStatusControl: View {
    let allowSpinner: Bool
    @ObservedObject var updater = UpdateCheckerService.shared

    var body: some View {
        switch updater.state {
        case .available(let info):
            Button {
                updater.showUpdatePromptDialog = true
            } label: {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            }
            .buttonStyle(.borderless)
            .help(L10n.updateAvailableBanner(info.version))

        case .checking, .downloading, .installing:
            if allowSpinner {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .help(L10n.updateProcessing)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

        default:
            Button {
                updater.checkForUpdatesManually()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(L10n.checkForUpdatesTooltip)
        }
    }
}

// MARK: - Isolated Sidebar Row & Compact Rail Cell Views (Scoped Observation, Zero Structural View Swaps)

private struct SidebarAccountRowView: View {
    let instance: WebAppInstance
    let shortcutIndex: Int?
    let isActive: Bool
    let showAccountLabel: Bool
    let isSplitSecondary: Bool
    private let store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let runtime = sessionManager.runtime(for: instance.id)
        let hasUnreadCount = runtime.unreadCount > 0
        let showUnreadDot = !hasUnreadCount && runtime.hasUnreadDot
        let showSplitIcon = !hasUnreadCount && !showUnreadDot && isSplitSecondary
        let showHibernatedIcon = !hasUnreadCount && !showUnreadDot && !showSplitIcon && runtime.isHibernated
        let showShortcutHint = !hasUnreadCount && !showUnreadDot && !showSplitIcon && !showHibernatedIcon && (shortcutIndex ?? 99) < 9

        HStack(spacing: 10) {
            AppInstanceAvatarView(instance: instance, size: 28, showBadgePill: true)
                .opacity(runtime.isHibernated ? 0.55 : 1.0)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    Text(instance.name)
                        .font(.body.weight(isActive ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Image(systemName: "bell.slash.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .opacity(instance.notificationsMuted ? 1 : 0.0001)
                        .frame(width: instance.notificationsMuted ? nil : 0)
                }

                if showAccountLabel {
                    let subtitle = instance.accountLabel.isEmpty
                        ? (instance.baseURL.host ?? "")
                        : instance.accountLabel
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            // Fixed trailing indicator stack: uses 0.0001 alpha (rounds to 0/255) instead of 0
            // so SwiftUI's DisplayList never culls/re-adds _NSGraphicsView subviews on badge updates.
            ZStack(alignment: .trailing) {
                Text(runtime.unreadCount > 99 ? "99+" : "\(max(1, runtime.unreadCount))")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.red))
                    .opacity(hasUnreadCount ? 1 : 0.0001)

                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                    .opacity(showUnreadDot ? 1 : 0.0001)

                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .opacity(showSplitIcon ? 1 : 0.0001)

                Image(systemName: "moon.zzz")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .opacity(showHibernatedIcon ? 1 : 0.0001)

                Text(shortcutIndex.map { $0 < 9 ? "⌘\($0 + 1)" : "" } ?? "")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .opacity(showShortcutHint ? 1 : 0.0001)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            SelectionHighlightBackground(
                isActive: isActive,
                cornerRadius: 7,
                activeAlpha: 0.18
            )
        )
        .contentShape(Rectangle())
        .help(instance.displayTitle)
        .onTapGesture {
            store.selectInstance(instance.id)
        }
        .contextMenu {
            InstanceAccountContextMenuItems(instance: instance, runtime: runtime)
        }
    }
}

private struct CompactAccountIconCellView: View {
    let instance: WebAppInstance
    let index: Int
    let isActive: Bool
    let isSplitSecondary: Bool
    private let store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let runtime = sessionManager.runtime(for: instance.id)
        let shortcutHint = index < 9 ? " (⌘\(index + 1))" : ""
        let hasUnreadCount = runtime.unreadCount > 0
        let showUnreadDot = !hasUnreadCount && runtime.hasUnreadDot

        ZStack(alignment: .leading) {
            CompactActiveIndicatorView(
                isActive: isActive,
                isSplitSecondary: isSplitSecondary
            )

            HStack {
                Spacer(minLength: 0)

                ZStack(alignment: .topTrailing) {
                    AppInstanceAvatarView(instance: instance, size: 38, showBadgePill: true)
                        .opacity(runtime.isHibernated ? 0.55 : 1.0)
                        .padding(5)
                        .background(
                            SelectionHighlightBackground(
                                isActive: isActive,
                                cornerRadius: 11,
                                activeAlpha: 0.16
                            )
                        )

                    Text(runtime.unreadCount > 99 ? "99+" : "\(max(1, runtime.unreadCount))")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.red))
                        .offset(x: 3, y: -1)
                        .opacity(hasUnreadCount ? 1 : 0.0001)

                    Circle()
                        .fill(Color.red)
                        .frame(width: 9, height: 9)
                        .offset(x: 1, y: 0)
                        .opacity(showUnreadDot ? 1 : 0.0001)
                }

                Spacer(minLength: 0)
            }
        }
        .frame(width: 64, height: 48)
        .contentShape(Rectangle())
        .help("\(instance.displayTitle)\(shortcutHint)")
        .onTapGesture {
            store.selectInstance(instance.id)
        }
        .contextMenu {
            InstanceAccountContextMenuItems(instance: instance, runtime: runtime)
        }
    }
}

private struct InstanceAccountContextMenuItems: View {
    let instance: WebAppInstance
    let runtime: InstanceRuntimeModel
    @ObservedObject var store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        Button {
            store.addAnotherAccount(basedOn: instance)
        } label: {
            Label(L10n.ctxAddAnotherAccount(instance.name), systemImage: "person.crop.circle.badge.plus")
        }

        Divider()

        Button {
            sessionManager.openDetachedWindow(for: instance)
        } label: {
            Label(L10n.ctxDetachWindow, systemImage: "macwindow.on.rectangle")
        }

        if store.activeInstanceID != instance.id {
            Button {
                if store.secondarySplitInstanceID == instance.id {
                    store.secondarySplitInstanceID = nil
                } else {
                    store.secondarySplitInstanceID = instance.id
                }
            } label: {
                Label(
                    store.secondarySplitInstanceID == instance.id
                        ? L10n.ctxCloseSideBySide
                        : L10n.ctxOpenSideBySide,
                    systemImage: "rectangle.split.2x1"
                )
            }
        }

        Button {
            _ = try? store.exportDedicatedDesktopApp(for: instance.id, launchAfterExport: false, pinToDock: false)
        } label: {
            Label(L10n.ctxExportDedicatedApp, systemImage: "app.badge.checkmark")
        }

        Divider()

        Button {
            sessionManager.reload(instanceID: instance.id)
        } label: {
            Label(L10n.ctxReloadPage, systemImage: "arrow.clockwise")
        }

        Button {
            Task { @MainActor in
                if let png = await AppIconFetcher.shared.fetchBestIcon(
                    catalogID: instance.catalogID,
                    appName: instance.name,
                    siteURL: instance.baseURL
                ) {
                    store.updateIconSilently(instanceID: instance.id, pngData: png)
                    store.showToast(L10n.iconUpdatedToast(instance.name))
                }
            }
        } label: {
            Label(L10n.ctxRefetchIcon, systemImage: "sparkles")
        }

        if runtime.isHibernated {
            Button {
                sessionManager.wakeInstance(instance)
            } label: {
                Label(L10n.ctxWakeAccount, systemImage: "bolt.fill")
            }
        } else {
            Button {
                sessionManager.hibernateInstance(instance.id)
            } label: {
                Label(L10n.ctxHibernateAccount, systemImage: "moon.zzz.fill")
            }
        }

        Button {
            store.editingInstance = instance
        } label: {
            Label(L10n.ctxCustomizeAccount, systemImage: "slider.horizontal.3")
        }

        Divider()

        Button(role: .destructive) {
            store.removeInstance(instance.id, clearWebsiteData: true)
        } label: {
            Label(L10n.ctxDeleteAccount, systemImage: "trash")
        }
    }
}

// MARK: - Isolated Runtime Subtitle & Toolbar Subviews (Prevents Rebuilding Detail Tree on URL/Nav Changes)

private struct ActiveRuntimeSubtitleModifier: ViewModifier {
    let instance: WebAppInstance
    private let sessionManager = WebSessionManager.shared

    func body(content: Content) -> some View {
        let runtime = sessionManager.runtime(for: instance.id)
        content
            .navigationTitle(instance.displayTitle)
            .navigationSubtitle(runtime.currentURL?.host ?? instance.baseURL.host ?? "")
    }
}

private struct ToolbarHistoryButtonsView: View {
    let instanceID: UUID
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let runtime = sessionManager.runtime(for: instanceID)
        HStack(spacing: 2) {
            Button {
                sessionManager.goBack(instanceID: instanceID)
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!runtime.canGoBack)
            .help(L10n.goBackTooltip)

            Button {
                sessionManager.goForward(instanceID: instanceID)
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!runtime.canGoForward)
            .help(L10n.goForwardTooltip)
        }
    }
}

private struct ToolbarExternalBrowserButtonView: View {
    let active: WebAppInstance
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let currentURL = sessionManager.runtime(for: active.id).currentURL
        Button {
            guard let url = currentURL else { return }
            LinkRouter.openInExternalBrowser(
                url,
                preferredBrowserBundleID: active.preferredExternalBrowserBundleID
            )
        } label: {
            Image(systemName: "safari")
        }
        .disabled(currentURL == nil)
        .help(L10n.openCurrentInExternalBrowserTooltip)
    }
}

private struct ToolbarDownloadsButtonView: View {
    @ObservedObject var store = WorkspaceStore.shared
    private let downloadStore = DownloadStore.shared

    var body: some View {
        Button {
            store.isDownloadsPopoverShown.toggle()
        } label: {
            Image(systemName: downloadStore.hasDownloads ? "arrow.down.circle.fill" : "arrow.down.circle")
                .foregroundStyle(downloadStore.hasDownloads ? Color.blue : Color.secondary)
        }
        .disabled(!downloadStore.hasDownloads)
        .popover(isPresented: $store.isDownloadsPopoverShown) {
            DownloadsPopoverView()
        }
        .help(L10n.downloadsTooltip)
    }
}

// MARK: - Detail Column & Unified macOS Toolbar

private struct WorkspaceDetailPaneView: View {
    @ObservedObject var store = WorkspaceStore.shared
    @ObservedObject var updater = UpdateCheckerService.shared
    private let sessionManager = WebSessionManager.shared
    private let layout = WorkspaceLayoutModel.shared

    var body: some View {
        if let active = store.activeInstance {
            VStack(spacing: 0) {
                if store.isFindBarVisible {
                    findInPageBar
                    Divider()
                }

                mainContentArea(activeInstance: active)
            }
            .modifier(ActiveRuntimeSubtitleModifier(instance: active))
            .toolbar(id: "webbox.main.toolbar") {
                if !store.isStandaloneMode || store.showStandaloneToolbar {
                    unifiedToolbarContent(for: active)
                }
            }
        } else {
            emptyWorkspaceWelcomeView
                .navigationTitle("WebBox")
        }
    }

    @ToolbarContentBuilder
    private func unifiedToolbarContent(for active: WebAppInstance) -> some CustomizableToolbarContent {
        navigationToolbarCluster(for: active)
        primaryActionToolbarCluster(for: active)
    }

    @ToolbarContentBuilder
    private func navigationToolbarCluster(for active: WebAppInstance) -> some CustomizableToolbarContent {
        // Left / Navigation Cluster (Stable explicit IDs prevent AppKit NSToolbarItemViewer churn)
        ToolbarItem(id: "nav.sidebarToggle", placement: .navigation) {
            if !store.isStandaloneMode {
                Button {
                    store.toggleSidebarCompactMode()
                } label: {
                    Image(systemName: store.preferences.isSidebarCompact && store.preferences.isSidebarVisible
                        ? "arrow.right.to.line.compact"
                        : "sidebar.squares.leading")
                }
                .help(L10n.sidebarCollapseTooltip)
            }
        }

        ToolbarItem(id: "nav.history", placement: .navigation) {
            ToolbarHistoryButtonsView(instanceID: active.id)
        }

        ToolbarItem(id: "nav.reload", placement: .navigation) {
            Button {
                sessionManager.reload(instanceID: active.id)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help(L10n.reloadWithCacheTip)
        }

        ToolbarItem(id: "nav.home", placement: .navigation) {
            Button {
                sessionManager.goHome(instanceID: active.id)
            } label: {
                Image(systemName: "house")
            }
            .help(L10n.homeTooltip)
        }

        ToolbarItem(id: "nav.quickSwitch", placement: .navigation) {
            if !store.isStandaloneMode && !store.preferences.isSidebarVisible {
                QuickSwitchAccountToolbarMenu(active: active)
            }
        }
    }

    @ToolbarContentBuilder
    private func primaryActionToolbarCluster(for active: WebAppInstance) -> some CustomizableToolbarContent {
        let effectiveLinkMode = store.effectiveLinkRoutingMode(for: active)
        let openTabsCount = store.visibleInAppTabs.count

        // Right / Primary Action Cluster
        ToolbarItem(id: "action.update", placement: .primaryAction) {
            if let updateInfo = updater.availableUpdateInfo {
                Button {
                    updater.showUpdatePromptDialog = true
                } label: {
                    Label(L10n.updateButton(updateInfo.version), systemImage: "arrow.down.circle.fill")
                }
                .tint(.green)
                .help(L10n.updateAvailableTooltip)
            }
        }

        ToolbarItem(id: "action.addAccount", placement: .primaryAction) {
            if !store.isStandaloneMode {
                Button {
                    store.addAnotherAccount(basedOn: active)
                } label: {
                    Label(L10n.addAnotherAccount(of: active.name), systemImage: "person.badge.plus")
                }
                .help(L10n.menuCloneAccount)
            }
        }

        ToolbarItem(id: "action.linkMode", placement: .primaryAction) {
            Menu {
                Section(L10n.linkModeForAccount(active.displayTitle)) {
                    ForEach(LinkRoutingMode.allCases) { mode in
                        Button {
                            var updated = active
                            updated.linkRoutingMode = mode
                            store.updateInstance(updated)
                            store.showToast(L10n.linkModeCurrent(mode.title))
                        } label: {
                            HStack {
                                Label(mode.title, systemImage: mode.symbolName)
                                if active.linkRoutingMode == mode {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                Divider()

                Toggle(
                    L10n.inAppBrowserSplitLayout,
                    isOn: Binding(
                        get: { store.preferences.inAppBrowserLayout == .splitRight },
                        set: { isSplit in
                            store.preferences.inAppBrowserLayout = isSplit ? .splitRight : .fullOverlay
                            store.save()
                        }
                    )
                )
            } label: {
                Label(effectiveLinkMode.shortTitle, systemImage: effectiveLinkMode.symbolName)
                    .labelStyle(.titleAndIcon)
            }
            .help(L10n.linkModeHelp)
        }

        ToolbarItem(id: "action.inAppBrowser", placement: .primaryAction) {
            Button {
                if openTabsCount == 0 {
                    if let url = URL(string: "https://www.google.com") {
                        store.openLinkInAppBrowser(url, for: active.id)
                    }
                } else {
                    store.isInAppBrowserVisible.toggle()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: store.isInAppBrowserVisible ? "globe.badge.chevron.backward" : "globe")
                    ToolbarTabCountLabelView(count: openTabsCount)
                }
            }
            .help(L10n.toggleInAppBrowserTooltip)
        }

        ToolbarItem(id: "action.splitScreen", placement: .primaryAction) {
            if !store.isStandaloneMode && store.instances.count > 1 {
                Menu {
                    if store.secondarySplitInstanceID != nil {
                        Button(L10n.closeSplitScreen) {
                            store.secondarySplitInstanceID = nil
                        }
                        Divider()
                    }
                    Section(L10n.openSecondAccountSideBySide) {
                        ForEach(store.instances) { candidate in
                            if candidate.id != active.id {
                                Button {
                                    store.secondarySplitInstanceID = candidate.id
                                } label: {
                                    HStack {
                                        Text(candidate.displayTitle)
                                        if store.secondarySplitInstanceID == candidate.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: store.secondarySplitInstanceID != nil ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                }
                .help(L10n.splitScreenTooltip)
            }
        }

        ToolbarItem(id: "action.downloads", placement: .primaryAction) {
            ToolbarDownloadsButtonView()
        }

        ToolbarItem(id: "action.externalBrowser", placement: .primaryAction) {
            ToolbarExternalBrowserButtonView(active: active)
        }

        ToolbarItem(id: "action.accountSettings", placement: .primaryAction) {
            Button {
                store.editingInstance = active
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .help(L10n.accountSettingsTooltip)
        }
    }

    // MARK: - Main Content Area (Pure AppKit Split Host — Zero Reparenting / _NSGraphicsView Churn)

    @ViewBuilder
    private func mainContentArea(activeInstance: WebAppInstance) -> some View {
        WorkspaceSplitContentView(
            isInAppVisible: store.isInAppBrowserVisible,
            layoutMode: store.preferences.inAppBrowserLayout,
            inAppSplitWidth: layout.inAppBrowserSplitWidth,
            onSplitWidthChanged: { newWidth in
                layout.inAppBrowserSplitWidth = newWidth
            }
        )
    }

    // MARK: - Find in Page Bar

    private var findInPageBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(L10n.findPlaceholder, text: $store.findQuery)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .onSubmit {
                    sessionManager.findInActiveWebView(store.findQuery, forward: true)
                }

            Button {
                sessionManager.findInActiveWebView(store.findQuery, forward: false)
            } label: {
                Image(systemName: "chevron.up")
            }
            .controlSize(.small)

            Button {
                sessionManager.findInActiveWebView(store.findQuery, forward: true)
            } label: {
                Image(systemName: "chevron.down")
            }
            .controlSize(.small)

            Spacer()

            Button(L10n.done) {
                store.isFindBarVisible = false
            }
            .controlSize(.small)
            .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.bar)
    }

    // MARK: - Empty Workspace Welcome View

    private var emptyWorkspaceWelcomeView: some View {
        ContentUnavailableView {
            Label(L10n.welcomeTitle, systemImage: "macwindow.on.rectangle")
        } description: {
            Text(L10n.welcomeDescription)
        } actions: {
            Button {
                store.isCatalogPresented = true
            } label: {
                Label(L10n.welcomeAddAppButton, systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct QuickSwitchAccountToolbarMenu: View {
    let active: WebAppInstance
    @ObservedObject var store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let backgroundHasUnread = sessionManager.unreadSummary.backgroundHasUnread

        Menu {
            Section(L10n.quickSwitchAccount) {
                ForEach(Array(store.filteredInstances.enumerated()), id: \.element.id) { idx, item in
                    QuickSwitchAccountMenuRow(item: item, idx: idx, isActive: item.id == active.id)
                }
            }

            Divider()

            Button {
                store.setSidebarDisplayMode(.compactIcons)
            } label: {
                Label(L10n.sidebarCollapseTooltip, systemImage: "sidebar.squares.leading")
            }

            Button {
                store.setSidebarDisplayMode(.expanded)
            } label: {
                Label(L10n.sidebarToggleFullTooltip, systemImage: "sidebar.leading")
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                AppInstanceAvatarView(instance: active, size: 20, showBadgePill: false)
                Circle()
                    .fill(Color.red)
                    .frame(width: 7, height: 7)
                    .offset(x: 3, y: -2)
                    .opacity(backgroundHasUnread ? 1 : 0)
            }
        }
        .help(L10n.quickSwitchWhenHidden)
    }
}

private struct QuickSwitchAccountMenuRow: View {
    let item: WebAppInstance
    let idx: Int
    let isActive: Bool
    private let store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared

    var body: some View {
        let itemRuntime = sessionManager.runtime(for: item.id)
        let unreadSuffix = itemRuntime.unreadCount > 0
            ? " (\(itemRuntime.unreadCount))"
            : (itemRuntime.hasUnreadDot ? " •" : "")
        Button {
            store.selectInstance(item.id)
        } label: {
            HStack {
                Text("\(idx < 9 ? "⌘\(idx + 1)  " : "")\(item.displayTitle)\(unreadSuffix)")
                if isActive {
                    Image(systemName: "checkmark")
                }
            }
        }
    }
}

// MARK: - Downloads Popover (Isolated Observation on DownloadStore.downloads)

private struct DownloadsPopoverView: View {
    @ObservedObject var store = WorkspaceStore.shared
    private let downloadStore = DownloadStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.downloadsPopoverTitle)
                    .font(.headline)
                Spacer()
                Button(L10n.clearList) {
                    downloadStore.clearAll()
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(downloadStore.downloads) { item in
                        HStack(spacing: 10) {
                            Image(systemName: item.state == .completed ? "checkmark.circle.fill" : "arrow.down.circle")
                                .foregroundStyle(item.state == .completed ? .green : .blue)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.filename)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let frac = item.progressFraction, item.state == .downloading {
                                    ProgressView(value: frac)
                                        .controlSize(.mini)
                                } else {
                                    Text(item.state == .completed ? L10n.downloadItemFinderHint(item.sourceInstanceTitle) : item.sourceInstanceTitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer(minLength: 4)

                            if let url = item.destinationURL, item.state == .completed {
                                Button(L10n.open) {
                                    NSWorkspace.shared.open(url)
                                }
                                .controlSize(.mini)

                                Button {
                                    store.revealFileInFinder(url)
                                    store.isDownloadsPopoverShown = false
                                } label: {
                                    Image(systemName: "magnifyingglass")
                                }
                                .controlSize(.mini)
                                .help(L10n.revealInFinderItemHint)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let url = item.destinationURL, item.state == .completed {
                                store.revealFileInFinder(url)
                                store.isDownloadsPopoverShown = false
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 230)

            Divider()

            // Quick Download Folder Footer Bar
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(store.resolvedDownloadsDirectoryURL().lastPathComponent)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(store.preferences.downloadsDirectory)

                Spacer()

                Button(L10n.openFolder) {
                    store.openDownloadsDirectory()
                }
                .controlSize(.mini)

                Button(L10n.downloadsChangeFolder) {
                    store.chooseDownloadsDirectory()
                }
                .controlSize(.mini)
            }
        }
        .padding(14)
        .frame(width: 375)
    }
}

// MARK: - GitHub Self-Update Modal Card

struct GitHubUpdateOverlayCard: View {
    @ObservedObject var updater = UpdateCheckerService.shared

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    if !updater.isBusy {
                        updater.showUpdatePromptDialog = false
                    }
                }

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.green)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.updateDialogTitle)
                            .font(.headline)
                        Text("github.com/\(UpdateCheckerService.githubOwner)/\(UpdateCheckerService.githubRepo)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !updater.isBusy {
                        Button {
                            updater.showUpdatePromptDialog = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()

                switch updater.state {
                case .available(let info):
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Text(L10n.updateDialogCurrent(updater.currentVersion))
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))

                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)

                            Text(L10n.updateDialogNew(info.version))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.green.opacity(0.15)))
                        }

                        if let notes = info.releaseNotes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            ScrollView {
                                Text(notes)
                                    .font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 160)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                            )
                        } else {
                            Text(L10n.updateDialogDesc)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Button(L10n.updateDialogViewOnGitHub) {
                            NSWorkspace.shared.open(info.releasePageURL)
                        }
                        Spacer()
                        Button(L10n.updateDialogLater) {
                            updater.showUpdatePromptDialog = false
                        }
                        Button {
                            updater.installAvailableUpdate()
                        } label: {
                            Label(L10n.updateDialogAutoUpdate(info.version), systemImage: "bolt.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .keyboardShortcut(.defaultAction)
                    }

                case .downloading(let ver, let pct):
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(L10n.updateDialogDownloading(ver))
                                .font(.callout.weight(.semibold))
                            Spacer()
                            Text("\(Int(pct * 100))%")
                                .font(.callout.monospacedDigit().weight(.bold))
                        }
                        ProgressView(value: pct)
                            .progressViewStyle(.linear)
                        Text(L10n.updateDialogDownloadingDesc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                case .installing(let ver):
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.updateDialogInstalling(ver))
                                .font(.callout.weight(.semibold))
                            Text(L10n.updateDialogInstallingDesc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)

                default:
                    Text(L10n.updateDialogCurrent(updater.currentVersion))
                        .font(.callout)
                    HStack {
                        Spacer()
                        Button(L10n.close) {
                            updater.showUpdatePromptDialog = false
                        }
                    }
                }
            }
            .padding(20)
            .frame(width: 500)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
            )
        }
    }
}

// MARK: - Zero-Churn AppKit Helpers (Toolbar Tab Counter + Split Content Container)

private struct ToolbarTabCountLabelView: NSViewRepresentable {
    let count: Int

    func makeNSView(context: Context) -> ToolbarTabCountNSView {
        let view = ToolbarTabCountNSView()
        view.update(count: count)
        return view
    }

    func updateNSView(_ nsView: ToolbarTabCountNSView, context: Context) {
        nsView.update(count: count)
    }
}

private final class ToolbarTabCountNSView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var lastCount: Int = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        label.textColor = .labelColor
        label.alignment = .center
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        if lastCount <= 0 {
            return NSSize(width: 0, height: 14)
        }
        let s = label.intrinsicContentSize
        return NSSize(width: ceil(s.width) + 2, height: 14)
    }

    func update(count: Int) {
        guard lastCount != count else { return }
        lastCount = count
        if count > 0 {
            label.stringValue = "\(count)"
            label.isHidden = false
        } else {
            label.stringValue = ""
            label.isHidden = true
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        label.frame = bounds
    }
}

private struct WorkspaceAccountsAreaView: View {
    @ObservedObject var store = WorkspaceStore.shared
    private let sessionManager = WebSessionManager.shared
    private let layout = WorkspaceLayoutModel.shared

    var body: some View {
        if let activeInstance = store.activeInstance {
            let secondAccount = store.secondarySplitInstance
            GeometryReader { geo in
                let availableWidth = max(1, geo.size.width)
                let hasSplit = secondAccount != nil
                let primaryWidth: CGFloat = {
                    guard hasSplit else { return availableWidth }
                    let usable = max(1, availableWidth - 1)
                    let desired = usable * layout.secondarySplitFraction
                    return min(max(300, desired), max(300, usable - 300))
                }()
                let secondaryWidth: CGFloat = hasSplit ? max(0, availableWidth - primaryWidth - 1) : 0

                HStack(spacing: 0) {
                    InstanceWebPaneView(instance: activeInstance)
                        .frame(width: primaryWidth)
                        .frame(maxHeight: .infinity)

                    if let secondAccount {
                        Divider()
                            .overlay(
                                Color.clear
                                    .frame(width: 6)
                                    .contentShape(Rectangle())
                                    .onHover { hovering in
                                        if hovering {
                                            NSCursor.resizeLeftRight.push()
                                        } else {
                                            NSCursor.pop()
                                        }
                                    }
                                    .gesture(
                                        DragGesture(minimumDistance: 1)
                                            .onChanged { value in
                                                let usable = max(1, availableWidth - 1)
                                                if layout.secondaryDragStartFraction == nil {
                                                    layout.secondaryDragStartFraction = layout.secondarySplitFraction
                                                }
                                                let base = layout.secondaryDragStartFraction ?? 0.5
                                                let next = base + (value.translation.width / usable)
                                                layout.secondarySplitFraction = min(0.75, max(0.25, next))
                                            }
                                            .onEnded { _ in
                                                layout.secondaryDragStartFraction = nil
                                            }
                                    )
                            )

                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                AppInstanceAvatarView(instance: secondAccount, size: 20, showBadgePill: false)
                                Text(secondAccount.displayTitle)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Button {
                                    sessionManager.reload(instanceID: secondAccount.id)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .help(L10n.reloadPaneTooltip)

                                Button {
                                    store.secondarySplitInstanceID = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.closeSplitScreenTooltip)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.bar)

                            Divider()

                            InstanceWebPaneView(instance: secondAccount)
                        }
                        .frame(width: secondaryWidth)
                        .frame(maxHeight: .infinity)
                    }
                }
            }
        }
    }
}

private struct WorkspaceSplitContentView: NSViewRepresentable {
    let isInAppVisible: Bool
    let layoutMode: InAppBrowserLayoutMode
    let inAppSplitWidth: CGFloat
    let onSplitWidthChanged: (CGFloat) -> Void

    func makeNSView(context: Context) -> WorkspaceSplitContentNSView {
        let container = WorkspaceSplitContentNSView()
        container.onSplitWidthChanged = onSplitWidthChanged
        container.update(
            isInAppVisible: isInAppVisible,
            layoutMode: layoutMode,
            inAppSplitWidth: inAppSplitWidth
        )
        return container
    }

    func updateNSView(_ nsView: WorkspaceSplitContentNSView, context: Context) {
        nsView.onSplitWidthChanged = onSplitWidthChanged
        nsView.update(
            isInAppVisible: isInAppVisible,
            layoutMode: layoutMode,
            inAppSplitWidth: inAppSplitWidth
        )
    }
}

private final class WorkspaceSplitDividerNSView: NSView {
    var onDragDelta: ((CGFloat) -> Void)?
    var onDragStart: (() -> Void)?
    var onDragEnd: (() -> Void)?

    private let lineLayer = CALayer()
    private var dragStartScreenX: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        lineLayer.backgroundColor = NSColor.separatorColor.cgColor
        layer?.addSublayer(lineLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lineLayer.frame = CGRect(x: floor(bounds.width / 2.0), y: 0, width: 1, height: bounds.height)
        CATransaction.commit()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartScreenX = NSEvent.mouseLocation.x
        onDragStart?()
    }

    override func mouseDragged(with event: NSEvent) {
        let delta = NSEvent.mouseLocation.x - dragStartScreenX
        onDragDelta?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnd?()
    }
}

private final class WorkspaceSplitContentNSView: NSView {
    var onSplitWidthChanged: ((CGFloat) -> Void)?

    private let accountsHost: HideableHostingView<WorkspaceAccountsAreaView>
    private let dividerView = WorkspaceSplitDividerNSView()
    private let inAppHost: HideableHostingView<InAppBrowserPaneView>

    private var isInAppVisible: Bool = false
    private var layoutMode: InAppBrowserLayoutMode = .splitRight
    private var splitWidth: CGFloat = 460
    private var dragStartWidth: CGFloat = 460

    override init(frame frameRect: NSRect) {
        self.accountsHost = HideableHostingView(rootView: WorkspaceAccountsAreaView())
        self.inAppHost = HideableHostingView(rootView: InAppBrowserPaneView())
        super.init(frame: frameRect)
        wantsLayer = true

        accountsHost.translatesAutoresizingMaskIntoConstraints = true
        addSubview(accountsHost)

        dividerView.translatesAutoresizingMaskIntoConstraints = true
        dividerView.isHidden = true
        dividerView.onDragStart = { [weak self] in
            guard let self else { return }
            self.dragStartWidth = self.clampedSplitWidth(for: self.bounds.width)
        }
        dividerView.onDragDelta = { [weak self] dx in
            guard let self else { return }
            let maxAllowed = max(320, self.bounds.width - 360)
            let updated = min(maxAllowed, max(320, self.dragStartWidth - dx))
            self.splitWidth = updated
            self.needsLayout = true
            self.onSplitWidthChanged?(updated)
        }
        addSubview(dividerView)

        inAppHost.translatesAutoresizingMaskIntoConstraints = true
        inAppHost.frame = NSRect(x: -10_000, y: -10_000, width: 460, height: 600)
        inAppHost.isHidden = true
        addSubview(inAppHost)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for subview in subviews.reversed() where !subview.isHidden {
            if let hit = subview.hitTest(local) {
                return hit
            }
        }
        return nil
    }

    func update(
        isInAppVisible: Bool,
        layoutMode: InAppBrowserLayoutMode,
        inAppSplitWidth: CGFloat
    ) {
        let changed = self.isInAppVisible != isInAppVisible
            || self.layoutMode != layoutMode
            || abs(self.splitWidth - inAppSplitWidth) > 0.5
        guard changed else { return }
        self.isInAppVisible = isInAppVisible
        self.layoutMode = layoutMode
        self.splitWidth = inAppSplitWidth
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func clampedSplitWidth(for totalWidth: CGFloat) -> CGFloat {
        let maxAllowed = max(320, totalWidth - 360)
        return min(maxAllowed, max(320, splitWidth))
    }

    private func parkOffscreen(_ view: NSView, fallbackSize: NSSize) {
        let keptSize = NSSize(
            width: max(fallbackSize.width, view.frame.width),
            height: max(fallbackSize.height, view.frame.height)
        )
        let offscreen = NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: keptSize)
        if view.frame != offscreen {
            view.frame = offscreen
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        guard w >= 1 && h >= 1 else { return }

        if !isInAppVisible {
            if accountsHost.isHidden { accountsHost.isHidden = false }
            let fullRect = NSRect(x: 0, y: 0, width: w, height: h)
            if accountsHost.frame != fullRect { accountsHost.frame = fullRect }
            if !dividerView.isHidden { dividerView.isHidden = true }
            if !inAppHost.isHidden { inAppHost.isHidden = true }
            parkOffscreen(inAppHost, fallbackSize: NSSize(width: 460, height: max(400, h)))
            return
        }

        if layoutMode == .fullOverlay {
            if !accountsHost.isHidden { accountsHost.isHidden = true }
            parkOffscreen(accountsHost, fallbackSize: NSSize(width: max(400, w), height: max(400, h)))
            if !dividerView.isHidden { dividerView.isHidden = true }
            if inAppHost.isHidden { inAppHost.isHidden = false }
            let fullRect = NSRect(x: 0, y: 0, width: w, height: h)
            if inAppHost.frame != fullRect { inAppHost.frame = fullRect }
            return
        }

        let inAppW = clampedSplitWidth(for: w)
        let accountsW = max(0, w - inAppW - 1)
        let accountsRect = NSRect(x: 0, y: 0, width: accountsW, height: h)
        let dividerRect = NSRect(x: accountsW - 3, y: 0, width: 7, height: h)
        let inAppRect = NSRect(x: accountsW + 1, y: 0, width: inAppW, height: h)

        if accountsHost.isHidden { accountsHost.isHidden = false }
        if accountsHost.frame != accountsRect { accountsHost.frame = accountsRect }

        if dividerView.isHidden { dividerView.isHidden = false }
        if dividerView.frame != dividerRect { dividerView.frame = dividerRect }

        if inAppHost.isHidden { inAppHost.isHidden = false }
        if inAppHost.frame != inAppRect { inAppHost.frame = inAppRect }
    }
}
