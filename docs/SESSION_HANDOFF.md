# WebBox — Session Handoff

- **Updated:** 2026-12-02 15:02 +07:00
- **Machine:** `hunglx` (iMac, macOS 27.2.1 build 26B131, arm64, Swift 6.4.2 CLT)
- **Branch / Version:** `main`, v1.0.10 (Build 11), installed at `/Applications/WebBox.app` (Universal Binary `arm64 + x86_64`, live PID `40076`)
- **Remotes:** Forgejo `origin` (`git@git.spmph.edu.vn:apps/webbox.git`) and GitHub `github` (`git@github.com:hungmtuci/WebBox.git`)

## Completed Work (`docs/WORK_ORDER_2026-12-02_memory-leak.md` + v1.0.10 Hotfix)

1. **W1 (`54317e5`) — `fix(ui): eliminate AppKit subview churn causing KVO dependency leak`**
   - Replaced dynamic `NavigationSplitView` / `List` / `HSplitView` / `.opacity(0)` / `.frame(width: 0)` subview teardown with persistent AppKit hosts (`PersistentHostingContainer`, `WorkspaceSplitContentNSView`), CALayer-backed `NativeProgressBarView` / `SelectionHighlightBackground` / `CompactActiveIndicatorView`, pooled AppKit tab pills (`PooledInAppTabStripNSView`), bounded in-app `InAppTabWebController` pool (up to 2 per `profileID`), and isolated toolbar items.
   - Measured 3-phase + idle KVO benchmark: baseline v1.0.8 `+2,102` → after W1 **`+435`** (< 500 Accept).

2. **W2 (`af14de7`) — `chore(idle): guard hidden spinners, verify idle CPU, bump WebBox to 1.0.9`**
   - Measured 60s idle CPU (`0` `CVDisplayLink`/`CADisplayLink` hits): visible **`0.150%`**, minimized **`0.033%`**, hidden **`0.017%`**.

3. **Hotfix v1.0.10 (Build 11) — `fix(ui): prevent hidden NSHostingView overlays from intercepting WebView clicks and drops`**
   - **Root cause found via live AppKit `hitTest(_:)` & drag-target scan:** On macOS 27, `SwiftUI.NSHostingView.hitTest(_:)` ignores `self.isHidden`, so hidden `inAppHost` (`460×600` inside `WorkspaceSplitContentNSView`, added on top of `accountsHost`) intercepted every click and drag event across `x = 66..525` of the active `WKWebView` (blocking Zalo contact selection and file attachments), while hidden `ExpandedSidebarColumnView`'s `_PlatformDraggingDestinationView`s remained over `x = 8..228`.
   - **Fix:** Added `HideableHostingView<Content>` (returns `nil` from `hitTest(_:)` when `isHidden`), explicit hidden-subview filtering in `WorkspaceSplitContentNSView.hitTest(_:)` and `WebHostWrapperNSView.hitTest(_:)`, and parked hidden `NSHostingView`s off-screen (`x = -10_000, y = -10_000`, retaining non-zero size so SwiftUI never tears down subviews).
   - **Verified on release build:**
     - `hitTest(_:)` across 36/36 points (`x = 66..700`, `y = 120..500`): **`BAD_WEBVIEW_HITS=0`** — 100% hit `WebBoxWKWebView`.
     - Zero drag-destination overlap (`_PlatformDraggingDestinationView` parked at `x = -9992`, `hiddenOrHasHiddenAncestor = 1`; only `WebBoxWKWebView` active at `x = 65..820`).
     - Warm KVO toggle test (50× sidebar compact toggle + 50× account switch): **`WARM_T0 KVO=2756 → WARM_T1 KVO=2756 (delta=+0), BAD_HITS=0`**.
   - Built Universal Binary (`x86_64 arm64`) via `./build_webbox.sh` and deployed to `/Applications/WebBox.app` (PID `40076`).
