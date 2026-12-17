import Foundation
import AppKit
import SwiftUI

// MARK: - Link Routing & Browser Modes

enum LinkRoutingMode: String, Codable, CaseIterable, Identifiable {
    case useGlobal = "useGlobal"
    case askEveryTime = "askEveryTime"
    case inAppBrowser = "inAppBrowser"
    case externalBrowser = "externalBrowser"

    var id: String { rawValue }

    static var globalSelectableCases: [LinkRoutingMode] {
        [.askEveryTime, .inAppBrowser, .externalBrowser]
    }

    @MainActor
    var title: String {
        switch self {
        case .useGlobal:
            return L10n.s("Theo cài đặt chung", "Follow Global Default")
        case .askEveryTime:
            return L10n.s("Hỏi nhanh mỗi khi bấm link", "Ask Every Time")
        case .inAppBrowser:
            return L10n.s("Mở bằng Trình duyệt trong App", "Open in In-App Browser")
        case .externalBrowser:
            return L10n.s("Mở bằng Trình duyệt ngoài (macOS)", "Open in External Browser (macOS)")
        }
    }

    @MainActor
    var shortTitle: String {
        switch self {
        case .useGlobal: return L10n.s("Mặc định chung", "Global Default")
        case .askEveryTime: return L10n.s("Hỏi mỗi lần", "Ask Every Time")
        case .inAppBrowser: return L10n.s("Trong App", "In-App")
        case .externalBrowser: return L10n.s("Trình duyệt ngoài", "External Browser")
        }
    }

    @MainActor
    var subtitle: String {
        switch self {
        case .useGlobal:
            return L10n.s("Sử dụng chế độ mở link mặc định của WebBox", "Use WebBox's default link routing mode")
        case .askEveryTime:
            return L10n.s("Hiện bảng chọn nhanh: Mở trong App hoặc Mở trình duyệt ngoài", "Show quick picker: Open in App or Open in External Browser")
        case .inAppBrowser:
            return L10n.s("Mở ngay trong khung trình duyệt tích hợp (có nút chuyển ra ngoài)", "Open directly in the built-in browser pane (with external browser button)")
        case .externalBrowser:
            return L10n.s("Tự động mở bằng Safari, Chrome, Arc... trên hệ thống", "Automatically open in Safari, Chrome, Arc... on macOS")
        }
    }

    var symbolName: String {
        switch self {
        case .useGlobal: return "gearshape.2"
        case .askEveryTime: return "questionmark.bubble.fill"
        case .inAppBrowser: return "sidebar.right"
        case .externalBrowser: return "safari.fill"
        }
    }
}

enum InAppBrowserLayoutMode: String, Codable, CaseIterable, Identifiable {
    case splitRight = "splitRight"
    case fullOverlay = "fullOverlay"

    var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .splitRight: return L10n.s("Chia đôi cạnh bên (Vừa xem link vừa chat)", "Split Right (Browse links while chatting)")
        case .fullOverlay: return L10n.s("Toàn khung cửa sổ (Như tab trình duyệt)", "Full Window Overlay (Like browser tab)")
        }
    }

    var symbolName: String {
        switch self {
        case .splitRight: return "rectangle.split.2x1"
        case .fullOverlay: return "macwindow"
        }
    }
}

struct BrowserVersionInfo: Equatable, Sendable {
    let major: Int
    let minor: Int
    let rawVersion: String
    let source: String

    var majorMinorString: String {
        "\(major).\(minor)"
    }

    var underscoreMajorMinorString: String {
        "\(major)_\(minor)"
    }
}

enum SystemUserAgentResolver {
    static let safariBundlePlistPaths: [String] = [
        "/Applications/Safari.app/Contents/Info.plist",
        "/System/Cryptexes/App/System/Applications/Safari.app/Contents/Info.plist"
    ]

    static let chromeBundlePlistPaths: [String] = [
        "/Applications/Google Chrome.app/Contents/Info.plist"
    ]

    /// Fallback Chrome major version used only if Google Chrome.app is not installed (refresh each release).
    static let fallbackChromeMajorVersion: Int = 159

    struct CachedEnvironment: Sendable {
        let safariVersion: BrowserVersionInfo
        let chromeVersion: BrowserVersionInfo
        let safariApplicationName: String
        let safariMacUserAgent: String
        let chromeMacUserAgent: String
        let mobileIOSUserAgent: String
    }

    /// Computed once per launch and cached in memory (zero file I/O per WebView).
    static let current: CachedEnvironment = buildEnvironment()

    static func buildEnvironment() -> CachedEnvironment {
        let safariVer = detectInstalledSafariVersion()
        let chromeVer = detectInstalledChromeVersion()

        let safariAppName = "Version/\(safariVer.majorMinorString) Safari/605.1.15"
        let safariMacUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) \(safariAppName)"
        let chromeMacUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromeVer.major).0.0.0 Safari/537.36"
        let mobileIOSUA = "Mozilla/5.0 (iPhone; CPU iPhone OS \(safariVer.underscoreMajorMinorString) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safariVer.majorMinorString) Mobile/15E148 Safari/604.1"

        return CachedEnvironment(
            safariVersion: safariVer,
            chromeVersion: chromeVer,
            safariApplicationName: safariAppName,
            safariMacUserAgent: safariMacUA,
            chromeMacUserAgent: chromeMacUA,
            mobileIOSUserAgent: mobileIOSUA
        )
    }

    static func detectInstalledSafariVersion() -> BrowserVersionInfo {
        for path in safariBundlePlistPaths {
            if let versionString = readBundleShortVersion(atPlistPath: path),
               let parsed = parseMajorMinor(from: versionString) {
                return BrowserVersionInfo(
                    major: parsed.major,
                    minor: parsed.minor,
                    rawVersion: versionString,
                    source: path
                )
            }
        }
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let major = max(18, osVer.majorVersion)
        let minor = max(0, osVer.minorVersion)
        return BrowserVersionInfo(
            major: major,
            minor: minor,
            rawVersion: "\(osVer.majorVersion).\(osVer.minorVersion)",
            source: "ProcessInfo.operatingSystemVersion"
        )
    }

    static func detectInstalledChromeVersion() -> BrowserVersionInfo {
        for path in chromeBundlePlistPaths {
            if let versionString = readBundleShortVersion(atPlistPath: path),
               let parsed = parseMajorMinor(from: versionString) {
                return BrowserVersionInfo(
                    major: parsed.major,
                    minor: parsed.minor,
                    rawVersion: versionString,
                    source: path
                )
            }
        }
        return BrowserVersionInfo(
            major: fallbackChromeMajorVersion,
            minor: 0,
            rawVersion: "\(fallbackChromeMajorVersion).0.0.0",
            source: "release-fallback"
        )
    }

    static func readBundleShortVersion(atPlistPath path: String) -> String? {
        guard let dict = NSDictionary(contentsOfFile: path),
              let raw = dict["CFBundleShortVersionString"] as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func parseMajorMinor(from versionString: String) -> (major: Int, minor: Int)? {
        let parts = versionString.split(separator: ".", omittingEmptySubsequences: true)
        guard let majorStr = parts.first, let major = Int(majorStr), major > 0 else {
            return nil
        }
        let minor: Int
        if parts.count >= 2, let parsedMinor = Int(parts[1]), parsedMinor >= 0 {
            minor = parsedMinor
        } else {
            minor = 0
        }
        return (major, minor)
    }

    static func extractSafariMajorVersion(from userAgent: String) -> Int? {
        guard let range = userAgent.range(of: #"Version/(\d+)(?:\.(\d+))?"#, options: .regularExpression) else {
            return nil
        }
        let token = userAgent[range].dropFirst("Version/".count)
        let firstPart = token.split(separator: ".").first ?? ""
        return Int(firstPart)
    }

    static func extractChromeMajorVersion(from userAgent: String) -> Int? {
        guard let range = userAgent.range(of: #"Chrome/(\d+)"#, options: .regularExpression) else {
            return nil
        }
        let token = userAgent[range].dropFirst("Chrome/".count)
        return Int(token)
    }
}

enum UserAgentPreset: String, Codable, CaseIterable, Identifiable {
    case safariMac = "safariMac"
    case chromeMac = "chromeMac"
    case mobileIOS = "mobileIOS"
    case custom = "custom"

    var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .safariMac:
            return L10n.s("Safari macOS (Khuyên dùng - Chuẩn OAuth & Zalo/FB)", "Safari macOS (Recommended - Best for OAuth & Zalo/FB)")
        case .chromeMac:
            return L10n.s("Google Chrome macOS", "Google Chrome macOS")
        case .mobileIOS:
            return L10n.s("Safari iPhone (Giao diện Mobile)", "Safari iPhone (Mobile View)")
        case .custom:
            return L10n.s("Tuỳ chỉnh (Custom User-Agent)", "Custom User-Agent")
        }
    }

    /// Suffix for `WKWebViewConfiguration.applicationNameForUserAgent` so WebKit emits the
    /// native platform prefix followed by the installed Safari version.
    static var safariApplicationNameForUserAgent: String {
        SystemUserAgentResolver.current.safariApplicationName
    }

    func resolvedUserAgent(customValue: String) -> String {
        let env = SystemUserAgentResolver.current
        switch self {
        case .safariMac:
            return env.safariMacUserAgent
        case .chromeMac:
            return env.chromeMacUserAgent
        case .mobileIOS:
            return env.mobileIOSUserAgent
        case .custom:
            let trimmed = customValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? env.safariMacUserAgent : trimmed
        }
    }

    /// Returns `nil` when WebKit should construct the native macOS Safari User-Agent via
    /// `WKWebViewConfiguration.applicationNameForUserAgent` instead of overriding `customUserAgent`.
    func effectiveCustomUserAgent(customValue: String) -> String? {
        let env = SystemUserAgentResolver.current
        switch self {
        case .safariMac:
            return nil
        case .chromeMac:
            return env.chromeMacUserAgent
        case .mobileIOS:
            return env.mobileIOSUserAgent
        case .custom:
            let trimmed = customValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }
}

// MARK: - Spaces & Profiles

struct SpaceItem: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var symbolName: String
    var colorHex: String

    init(
        id: UUID = UUID(),
        name: String,
        symbolName: String = "square.grid.2x2.fill",
        colorHex: String = "#0A84FF"
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.colorHex = colorHex
    }
}

struct SessionProfileInfo: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var colorHex: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#0A84FF",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.createdAt = createdAt
    }
}

// MARK: - Disk-Backed Instance Icon Store

enum InstanceIconStore {
    private static let memoryCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 128
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    static var iconsDirectory: URL {
        let baseSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = baseSupport.appendingPathComponent("WebBox/Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fileURL(for instanceID: UUID) -> URL {
        iconsDirectory.appendingPathComponent("\(instanceID.uuidString).png")
    }

    /// Deterministic 64-bit FNV-1a hash computed once when icon data changes.
    static func computeRevision(for data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash == 0 ? 1 : hash
    }

    static func hasIconFile(for instanceID: UUID) -> Bool {
        let key = instanceID.uuidString as NSString
        if memoryCache.object(forKey: key) != nil {
            return true
        }
        return FileManager.default.fileExists(atPath: fileURL(for: instanceID).path)
    }

    @discardableResult
    static func saveIconData(_ data: Data, for instanceID: UUID) -> UInt64 {
        let url = fileURL(for: instanceID)
        try? data.write(to: url, options: .atomic)
        memoryCache.setObject(data as NSData, forKey: instanceID.uuidString as NSString, cost: data.count)
        return computeRevision(for: data)
    }

    static func loadIconData(for instanceID: UUID) -> Data? {
        let key = instanceID.uuidString as NSString
        if let cached = memoryCache.object(forKey: key) {
            return cached as Data
        }
        let url = fileURL(for: instanceID)
        if let diskData = try? Data(contentsOf: url), !diskData.isEmpty {
            memoryCache.setObject(diskData as NSData, forKey: key, cost: diskData.count)
            return diskData
        }
        if Bundle.main.url(forResource: "StandaloneApp", withExtension: "json") != nil,
           let bundledURL = Bundle.main.url(forResource: "InstanceIcon", withExtension: "png"),
           let bundledData = try? Data(contentsOf: bundledURL), !bundledData.isEmpty {
            memoryCache.setObject(bundledData as NSData, forKey: key, cost: bundledData.count)
            return bundledData
        }
        return nil
    }

    static func copyIconIfPresent(from sourceID: UUID, to destinationID: UUID) -> UInt64? {
        guard let data = loadIconData(for: sourceID), !data.isEmpty else { return nil }
        return saveIconData(data, for: destinationID)
    }

    static func removeIcon(for instanceID: UUID) {
        memoryCache.removeObject(forKey: instanceID.uuidString as NSString)
        try? FileManager.default.removeItem(at: fileURL(for: instanceID))
    }
}

// MARK: - Web App Instance (Multi-Account Unit)

struct WebAppInstance: Codable, Identifiable, Hashable {
    var id: UUID
    var catalogID: String?
    var name: String
    var accountLabel: String
    var badgeShortText: String
    var baseURLString: String
    var accentHex: String
    var monogram: String
    var symbolName: String?
    var iconRevision: UInt64?
    var profileID: UUID
    var spaceID: UUID?

    // Smart Link Handling
    var linkRoutingMode: LinkRoutingMode
    var preferredExternalBrowserBundleID: String?
    var unwrapRedirectLinks: Bool
    var inAppShareSession: Bool

    // Browser & Performance Options
    var userAgentPreset: UserAgentPreset
    var customUserAgent: String
    var pageZoom: Double
    var notificationsMuted: Bool
    var keepAwakeInBackground: Bool
    var customCSS: String

    // Dedicated .app Tracking
    var exportedAppPath: String?
    var createdAt: Date
    var sortOrder: Int

    var hasCustomIcon: Bool {
        iconRevision != nil
    }

    init(
        id: UUID = UUID(),
        catalogID: String? = nil,
        name: String,
        accountLabel: String = "",
        badgeShortText: String = "",
        baseURLString: String,
        accentHex: String = "#0A84FF",
        monogram: String = "W",
        symbolName: String? = nil,
        iconRevision: UInt64? = nil,
        profileID: UUID = UUID(),
        spaceID: UUID? = nil,
        linkRoutingMode: LinkRoutingMode = .useGlobal,
        preferredExternalBrowserBundleID: String? = nil,
        unwrapRedirectLinks: Bool = true,
        inAppShareSession: Bool = true,
        userAgentPreset: UserAgentPreset = .safariMac,
        customUserAgent: String = "",
        pageZoom: Double = 1.0,
        notificationsMuted: Bool = false,
        keepAwakeInBackground: Bool = true,
        customCSS: String = "",
        exportedAppPath: String? = nil,
        createdAt: Date = Date(),
        sortOrder: Int = 0
    ) {
        self.id = id
        self.catalogID = catalogID
        self.name = name
        self.accountLabel = accountLabel
        self.badgeShortText = badgeShortText
        self.baseURLString = baseURLString
        self.accentHex = accentHex
        self.monogram = monogram
        self.symbolName = symbolName
        self.iconRevision = iconRevision
        self.profileID = profileID
        self.spaceID = spaceID
        self.linkRoutingMode = linkRoutingMode
        self.preferredExternalBrowserBundleID = preferredExternalBrowserBundleID
        self.unwrapRedirectLinks = unwrapRedirectLinks
        self.inAppShareSession = inAppShareSession
        self.userAgentPreset = userAgentPreset
        self.customUserAgent = customUserAgent
        self.pageZoom = pageZoom
        self.notificationsMuted = notificationsMuted
        self.keepAwakeInBackground = keepAwakeInBackground
        self.customCSS = customCSS
        self.exportedAppPath = exportedAppPath
        self.createdAt = createdAt
        self.sortOrder = sortOrder
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case catalogID
        case name
        case accountLabel
        case badgeShortText
        case baseURLString
        case accentHex
        case monogram
        case symbolName
        case iconRevision
        case legacyCustomIconPNGData = "customIconPNGData"
        case profileID
        case spaceID
        case linkRoutingMode
        case preferredExternalBrowserBundleID
        case unwrapRedirectLinks
        case inAppShareSession
        case userAgentPreset
        case customUserAgent
        case pageZoom
        case notificationsMuted
        case keepAwakeInBackground
        case customCSS
        case exportedAppPath
        case createdAt
        case sortOrder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = try c.decode(UUID.self, forKey: .id)
        self.id = decodedID
        self.catalogID = try c.decodeIfPresent(String.self, forKey: .catalogID)
        self.name = try c.decode(String.self, forKey: .name)
        self.accountLabel = try c.decodeIfPresent(String.self, forKey: .accountLabel) ?? ""
        self.badgeShortText = try c.decodeIfPresent(String.self, forKey: .badgeShortText) ?? ""
        self.baseURLString = try c.decode(String.self, forKey: .baseURLString)
        self.accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#0A84FF"
        self.monogram = try c.decodeIfPresent(String.self, forKey: .monogram) ?? "W"
        self.symbolName = try c.decodeIfPresent(String.self, forKey: .symbolName)

        var resolvedRevision = try c.decodeIfPresent(UInt64.self, forKey: .iconRevision)
        if let legacyData = try c.decodeIfPresent(Data.self, forKey: .legacyCustomIconPNGData), !legacyData.isEmpty {
            resolvedRevision = InstanceIconStore.saveIconData(legacyData, for: decodedID)
        } else if resolvedRevision != nil && !InstanceIconStore.hasIconFile(for: decodedID) {
            if Bundle.main.url(forResource: "StandaloneApp", withExtension: "json") != nil,
               let bundledURL = Bundle.main.url(forResource: "InstanceIcon", withExtension: "png"),
               let bundledData = try? Data(contentsOf: bundledURL), !bundledData.isEmpty {
                resolvedRevision = InstanceIconStore.saveIconData(bundledData, for: decodedID)
            } else {
                resolvedRevision = nil
            }
        }
        self.iconRevision = resolvedRevision

        self.profileID = try c.decode(UUID.self, forKey: .profileID)
        self.spaceID = try c.decodeIfPresent(UUID.self, forKey: .spaceID)
        self.linkRoutingMode = try c.decodeIfPresent(LinkRoutingMode.self, forKey: .linkRoutingMode) ?? .useGlobal
        self.preferredExternalBrowserBundleID = try c.decodeIfPresent(String.self, forKey: .preferredExternalBrowserBundleID)
        self.unwrapRedirectLinks = try c.decodeIfPresent(Bool.self, forKey: .unwrapRedirectLinks) ?? true
        self.inAppShareSession = try c.decodeIfPresent(Bool.self, forKey: .inAppShareSession) ?? true
        self.userAgentPreset = try c.decodeIfPresent(UserAgentPreset.self, forKey: .userAgentPreset) ?? .safariMac
        self.customUserAgent = try c.decodeIfPresent(String.self, forKey: .customUserAgent) ?? ""
        self.pageZoom = try c.decodeIfPresent(Double.self, forKey: .pageZoom) ?? 1.0
        self.notificationsMuted = try c.decodeIfPresent(Bool.self, forKey: .notificationsMuted) ?? false
        self.keepAwakeInBackground = try c.decodeIfPresent(Bool.self, forKey: .keepAwakeInBackground) ?? true
        self.customCSS = try c.decodeIfPresent(String.self, forKey: .customCSS) ?? ""
        self.exportedAppPath = try c.decodeIfPresent(String.self, forKey: .exportedAppPath)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(catalogID, forKey: .catalogID)
        try c.encode(name, forKey: .name)
        try c.encode(accountLabel, forKey: .accountLabel)
        try c.encode(badgeShortText, forKey: .badgeShortText)
        try c.encode(baseURLString, forKey: .baseURLString)
        try c.encode(accentHex, forKey: .accentHex)
        try c.encode(monogram, forKey: .monogram)
        try c.encodeIfPresent(symbolName, forKey: .symbolName)
        try c.encodeIfPresent(iconRevision, forKey: .iconRevision)
        try c.encode(profileID, forKey: .profileID)
        try c.encodeIfPresent(spaceID, forKey: .spaceID)
        try c.encode(linkRoutingMode, forKey: .linkRoutingMode)
        try c.encodeIfPresent(preferredExternalBrowserBundleID, forKey: .preferredExternalBrowserBundleID)
        try c.encode(unwrapRedirectLinks, forKey: .unwrapRedirectLinks)
        try c.encode(inAppShareSession, forKey: .inAppShareSession)
        try c.encode(userAgentPreset, forKey: .userAgentPreset)
        try c.encode(customUserAgent, forKey: .customUserAgent)
        try c.encode(pageZoom, forKey: .pageZoom)
        try c.encode(notificationsMuted, forKey: .notificationsMuted)
        try c.encode(keepAwakeInBackground, forKey: .keepAwakeInBackground)
        try c.encode(customCSS, forKey: .customCSS)
        try c.encodeIfPresent(exportedAppPath, forKey: .exportedAppPath)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(sortOrder, forKey: .sortOrder)
    }

    var displayTitle: String {
        let trimmed = accountLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return name
        }
        return "\(name) — \(trimmed)"
    }

    var baseURL: URL {
        if let candidate = URL(string: baseURLString),
           let scheme = candidate.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = candidate.host,
           !host.isEmpty {
            return candidate
        }
        return URL(string: "https://example.com")!
    }

    var resolvedUserAgent: String {
        userAgentPreset.resolvedUserAgent(customValue: customUserAgent)
    }

    var effectiveCustomUserAgent: String? {
        userAgentPreset.effectiveCustomUserAgent(customValue: customUserAgent)
    }
}

// MARK: - Standalone Dedicated .app Manifest

struct StandaloneAppManifest: Codable {
    var instance: WebAppInstance
    var defaultLinkRoutingMode: LinkRoutingMode
    var inAppBrowserLayout: InAppBrowserLayoutMode
    var showNavigationToolbar: Bool
    var createdVersion: String
}

// MARK: - Sidebar Display Mode & Actionable Toast

enum SidebarDisplayMode: String, Codable, CaseIterable, Identifiable {
    case expanded = "expanded"
    case compactIcons = "compactIcons"
    case hidden = "hidden"

    var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .expanded:
            return L10n.s("Đầy đủ (Icon & Tên tài khoản)", "Full (Icons & Account names)")
        case .compactIcons:
            return L10n.s("Thu gọn (Chỉ hiện biểu tượng Icon)", "Compact (Icon rail only)")
        case .hidden:
            return L10n.s("Ẩn hoàn toàn", "Hidden completely")
        }
    }
}

struct WorkspaceToast: Identifiable, Equatable {
    let id: UUID
    let message: String
    let revealFileURL: URL?

    init(id: UUID = UUID(), message: String, revealFileURL: URL? = nil) {
        self.id = id
        self.message = message
        self.revealFileURL = revealFileURL
    }
}

// MARK: - Global Preferences

struct GlobalWorkspacePreferences: Codable {
    var defaultLinkRoutingMode: LinkRoutingMode = .askEveryTime
    var inAppBrowserLayout: InAppBrowserLayoutMode = .splitRight
    var globalDoNotDisturb: Bool = false
    var autoHibernateMinutes: Int = 0 // 0 = Tắt ngủ đông tự động
    var confirmBeforeClosingModifiedForms: Bool = false
    var enableDeveloperExtras: Bool = true
    var isSidebarVisible: Bool = true
    var isSidebarCompact: Bool = false
    var showAccountLabelsInSidebar: Bool = true
    var appLanguage: AppLanguage = .system
    var downloadsDirectory: String = Self.defaultDownloadsDirectoryPath
    var askWhereToSaveEachDownload: Bool = false
    var dedicatedAppsInstallDirectory: String = {
        let homeApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true).path
        return homeApps
    }()

    static var defaultDownloadsDirectoryPath: String {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true).path
    }

    var sidebarDisplayMode: SidebarDisplayMode {
        get {
            if !isSidebarVisible { return .hidden }
            return isSidebarCompact ? .compactIcons : .expanded
        }
        set {
            switch newValue {
            case .expanded:
                isSidebarVisible = true
                isSidebarCompact = false
            case .compactIcons:
                isSidebarVisible = true
                isSidebarCompact = true
            case .hidden:
                isSidebarVisible = false
            }
        }
    }

    init() {}

    enum CodingKeys: String, CodingKey {
        case defaultLinkRoutingMode
        case inAppBrowserLayout
        case globalDoNotDisturb
        case autoHibernateMinutes
        case confirmBeforeClosingModifiedForms
        case enableDeveloperExtras
        case isSidebarVisible
        case isSidebarCompact
        case showAccountLabelsInSidebar
        case appLanguage
        case downloadsDirectory
        case askWhereToSaveEachDownload
        case dedicatedAppsInstallDirectory
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultLinkRoutingMode = try c.decodeIfPresent(LinkRoutingMode.self, forKey: .defaultLinkRoutingMode) ?? .askEveryTime
        inAppBrowserLayout = try c.decodeIfPresent(InAppBrowserLayoutMode.self, forKey: .inAppBrowserLayout) ?? .splitRight
        globalDoNotDisturb = try c.decodeIfPresent(Bool.self, forKey: .globalDoNotDisturb) ?? false
        autoHibernateMinutes = try c.decodeIfPresent(Int.self, forKey: .autoHibernateMinutes) ?? 0
        confirmBeforeClosingModifiedForms = try c.decodeIfPresent(Bool.self, forKey: .confirmBeforeClosingModifiedForms) ?? false
        enableDeveloperExtras = try c.decodeIfPresent(Bool.self, forKey: .enableDeveloperExtras) ?? true
        isSidebarVisible = try c.decodeIfPresent(Bool.self, forKey: .isSidebarVisible) ?? true
        isSidebarCompact = try c.decodeIfPresent(Bool.self, forKey: .isSidebarCompact) ?? false
        showAccountLabelsInSidebar = try c.decodeIfPresent(Bool.self, forKey: .showAccountLabelsInSidebar) ?? true
        appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? .system
        downloadsDirectory = try c.decodeIfPresent(String.self, forKey: .downloadsDirectory) ?? Self.defaultDownloadsDirectoryPath
        askWhereToSaveEachDownload = try c.decodeIfPresent(Bool.self, forKey: .askWhereToSaveEachDownload) ?? false
        let defaultDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true).path
        dedicatedAppsInstallDirectory = try c.decodeIfPresent(String.self, forKey: .dedicatedAppsInstallDirectory) ?? defaultDir
    }
}

// MARK: - Runtime Link Prompt, In-App Browser Tab & Downloads

struct PendingLinkPrompt: Identifiable, Equatable {
    let id = UUID()
    let sourceInstanceID: UUID
    let sourceInstanceTitle: String
    let originalURL: URL
    let resolvedURL: URL
    let timestamp: Date = Date()

    var hostDisplay: String {
        resolvedURL.host ?? resolvedURL.absoluteString
    }

    var wasUnwrapped: Bool {
        originalURL.absoluteString != resolvedURL.absoluteString
    }
}

struct InAppBrowserTab: Identifiable, Equatable {
    let id: UUID
    let ownerInstanceID: UUID
    let profileID: UUID?
    let initialURL: URL

    init(
        id: UUID = UUID(),
        ownerInstanceID: UUID,
        profileID: UUID?,
        initialURL: URL
    ) {
        self.id = id
        self.ownerInstanceID = ownerInstanceID
        self.profileID = profileID
        self.initialURL = initialURL
    }
}

struct DownloadTaskItem: Identifiable, Equatable {
    let id: UUID
    let sourceInstanceTitle: String
    var filename: String
    var destinationURL: URL?
    var bytesReceived: Int64
    var expectedBytes: Int64
    var state: State
    let startedAt: Date

    enum State: Equatable {
        case downloading
        case completed
        case failed(String)
    }

    var progressFraction: Double? {
        guard expectedBytes > 0 else { return nil }
        return min(1.0, max(0.0, Double(bytesReceived) / Double(expectedBytes)))
    }
}

struct ExternalBrowserInfo: Identifiable, Hashable {
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    let name: String
    let appURL: URL
}

// MARK: - Color Hex Helper

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        case 3:
            (r, g, b) = (((int >> 8) & 0xF) * 17, ((int >> 4) & 0xF) * 17, (int & 0xF) * 17)
        default:
            (r, g, b) = (10, 132, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

extension NSColor {
    static func fromHex(_ hex: String) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        case 3:
            (r, g, b) = (((int >> 8) & 0xF) * 17, ((int >> 4) & 0xF) * 17, (int & 0xF) * 17)
        default:
            (r, g, b) = (10, 132, 255)
        }
        return NSColor(
            calibratedRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: 1.0
        )
    }
}
