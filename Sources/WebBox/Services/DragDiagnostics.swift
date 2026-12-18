import AppKit
import Foundation
import os
import WebKit

/// Debug-only drag-and-drop diagnostic logger (subsystem `com.webbox`, category `drag`).
/// Compiles to no-ops in Release builds unless specifically logging WebContent termination.
@MainActor
enum DragDiagnostics {
    private static let logger = Logger(subsystem: "com.webbox", category: "drag")

    static func logWebContentTerminated(ownerLabel: String, url: String, isInAppTab: Bool) {
        logger.error("webContentProcessDidTerminate owner=\(ownerLabel, privacy: .public) inAppTab=\(isInAppTab) url=\(url, privacy: .public)")
        #if DEBUG
        mirrorStderr("WEBCONTENT_TERMINATED owner=\(ownerLabel) inAppTab=\(isInAppTab) url=\(url)")
        #endif
    }

    #if DEBUG
    private static var lastUpdatedLogTime: CFAbsoluteTime = 0

    static var isStderrMirrorEnabled: Bool {
        ProcessInfo.processInfo.environment["WEBBOX_DRAG_DIAG"] == "1"
    }

    static func mirrorStderr(_ message: String) {
        guard isStderrMirrorEnabled else { return }
        let line = String(format: "[DRAG_DIAG %.3f] %@\n", CFAbsoluteTimeGetCurrent(), message)
        fputs(line, stderr)
        fflush(stderr)
    }

    static func logDragEvent(
        phase: String,
        webView: WebBoxWKWebView,
        operation: NSDragOperation? = nil,
        performed: Bool? = nil,
        location: NSPoint? = nil
    ) {
        if phase == "draggingUpdated" {
            let now = CFAbsoluteTimeGetCurrent()
            guard (now - lastUpdatedLogTime) >= 0.25 else { return }
            lastUpdatedLogTime = now
        }
        let owner = webView.ownerInstanceID?.uuidString.prefix(8).description ?? "nil"
        let title = webView.sourceTitleOverride ?? webView.url?.host ?? "unknown"
        let hidden = webView.isHidden
        let hiddenAnc = webView.isHiddenOrHasHiddenAncestor
        let hasWin = webView.window != nil
        let regCount = webView.registeredDraggedTypes.count
        let frameStr = NSStringFromRect(webView.frame)
        let opStr = operation.map { "\($0.rawValue)" } ?? "-"
        let perfStr = performed.map { $0 ? "true" : "false" } ?? "-"
        let locStr = location.map { String(format: "(%.1f,%.1f)", $0.x, $0.y) } ?? "-"
        let msg = "phase=\(phase) owner=\(owner) title=\(title) isHidden=\(hidden) hiddenAnc=\(hiddenAnc) hasWin=\(hasWin) regTypes=\(regCount) op=\(opStr) performed=\(perfStr) loc=\(locStr) frame=\(frameStr)"
        logger.notice("\(msg, privacy: .public)")
        mirrorStderr(msg)
    }

    static func logAttach(host: NSView, webView: WebBoxWKWebView?, reason: String) {
        let subviewSummary = host.subviews.enumerated().map { idx, sub -> String in
            let owner = (sub as? WebBoxWKWebView)?.ownerInstanceID?.uuidString.prefix(8).description ?? String(describing: type(of: sub))
            return "#\(idx):\(owner)[hid=\(sub.isHidden),reg=\(sub.registeredDraggedTypes.count),fr=\(NSStringFromRect(sub.frame))]"
        }.joined(separator: ", ")

        if let wv = webView {
            let owner = wv.ownerInstanceID?.uuidString.prefix(8).description ?? "nil"
            let ancestors = ancestorHiddenChain(for: wv)
            let msg = "attach(\(reason)) owner=\(owner) regTypes=\(wv.registeredDraggedTypes.count) isHidden=\(wv.isHidden) hiddenAnc=\(wv.isHiddenOrHasHiddenAncestor) hasWin=\(wv.window != nil) frame=\(NSStringFromRect(wv.frame)) ancestors=[\(ancestors)] hostSubviews=[\(subviewSummary)]"
            logger.notice("\(msg, privacy: .public)")
            mirrorStderr(msg)
        } else {
            let msg = "attach(\(reason)) webView=nil hostSubviews=[\(subviewSummary)]"
            logger.notice("\(msg, privacy: .public)")
            mirrorStderr(msg)
        }
    }

    static func logInAppVisibility(
        isVisible: Bool,
        layoutMode: String,
        accountsHost: NSView,
        inAppHost: NSView
    ) {
        let inAppWVs = collectWebViews(in: inAppHost).map { wv in
            "wv(reg=\(wv.registeredDraggedTypes.count),hid=\(wv.isHidden),hidAnc=\(wv.isHiddenOrHasHiddenAncestor),fr=\(NSStringFromRect(wv.frame)))"
        }.joined(separator: ",")
        let accWVs = collectWebViews(in: accountsHost).map { wv in
            let owner = wv.ownerInstanceID?.uuidString.prefix(8).description ?? "nil"
            return "wv(\(owner),reg=\(wv.registeredDraggedTypes.count),hid=\(wv.isHidden),hidAnc=\(wv.isHiddenOrHasHiddenAncestor),fr=\(NSStringFromRect(wv.frame)))"
        }.joined(separator: ",")
        let msg = "inAppLayout visible=\(isVisible) mode=\(layoutMode) accountsHost(hid=\(accountsHost.isHidden),fr=\(NSStringFromRect(accountsHost.frame)),wvs=[\(accWVs)]) inAppHost(hid=\(inAppHost.isHidden),fr=\(NSStringFromRect(inAppHost.frame)),wvs=[\(inAppWVs)])"
        logger.notice("\(msg, privacy: .public)")
        mirrorStderr(msg)
    }

    static func dumpRegisteredDragViews(in window: NSWindow?, tag: String) {
        guard let root = window?.contentView else {
            mirrorStderr("REG_DRAG_DUMP[\(tag)] no contentView")
            return
        }
        var lines: [String] = []
        var order = 0
        func walk(_ view: NSView, depth: Int) {
            order += 1
            if !view.registeredDraggedTypes.isEmpty {
                let winRect = view.convert(view.bounds, to: nil)
                let owner = (view as? WebBoxWKWebView)?.ownerInstanceID?.uuidString.prefix(8).description ?? ""
                let cls = String(describing: type(of: view))
                lines.append("z=\(order) d=\(depth) \(cls)\(owner.isEmpty ? "" : "(\(owner))") hid=\(view.isHidden) hidAnc=\(view.isHiddenOrHasHiddenAncestor) types=\(view.registeredDraggedTypes.count) winRect=\(NSStringFromRect(winRect))")
            }
            for sub in view.subviews {
                walk(sub, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        let summary = lines.joined(separator: " | ")
        logger.notice("REG_DRAG_DUMP[\(tag, privacy: .public)] count=\(lines.count) views=\(summary, privacy: .public)")
        mirrorStderr("REG_DRAG_DUMP[\(tag)] count=\(lines.count) views=\(summary)")
    }

    private static func ancestorHiddenChain(for view: NSView) -> String {
        var parts: [String] = []
        var cursor = view.superview
        var depth = 0
        while let current = cursor, depth < 10 {
            let name = String(describing: type(of: current))
            parts.append("\(name):\(current.isHidden ? "H" : "V")")
            cursor = current.superview
            depth += 1
        }
        return parts.joined(separator: "->")
    }

    private static func collectWebViews(in view: NSView) -> [WebBoxWKWebView] {
        var out: [WebBoxWKWebView] = []
        if let wv = view as? WebBoxWKWebView {
            out.append(wv)
        }
        for sub in view.subviews {
            out.append(contentsOf: collectWebViews(in: sub))
        }
        return out
    }
    #endif
}
