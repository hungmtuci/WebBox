# WebBox — Session Handoff

- **Updated:** 2026-12-18 18:50 +07:00
- **Machine:** `hunglx` (iMac, macOS 27.2.1 build 26B131, arm64, Swift 6.4.2 CLT)
- **Branch / Version:** `main`, v1.0.13 (Build 14), installed at `/Applications/WebBox.app` (Universal Binary `x86_64 + arm64`, live PID `75508`)
- **Remotes:** Forgejo `origin` (`git@git.spmph.edu.vn:apps/webbox.git`) and GitHub `github` (`git@github.com:hungmtuci/WebBox.git`)

## Completed Work

### 6. File Drag-and-Drop Stops Working Fix (`docs/WORK_ORDER_2026-12-18_drag-drop-stops.md`, D1 → D2) — v1.0.13 (Build 14)
- **Proven Root Cause (D1, Hypothesis 1):**
  - `WebHostWrapperNSView.attach(webView:)` (`Sources/WebBox/UI/WebContainerView.swift`) kept inactive sibling `WebBoxWKWebView`s pinned on-screen via 4-edge AutoLayout constraints and only hid them with `isHidden = true`.
  - Exact trigger: switching **Account A → Account B → back to Account A** (or Tab 1 → Tab 2 → back to Tab 1 in In-App Browser) leaves hidden B above visible A in z-order with identical window rect and `registeredDraggedTypes.count = 17`. AppKit CoreDrag hit-tests drag destinations by view frame & z-order without skipping hidden `WKWebView`s, so hidden B silently intercepted `draggingEntered`/`performDragOperation` (`isHidden=true hiddenAnc=true op=1 performed=true`) while visible A received nothing.
  - `⌘R` reload on Account A did **not** restore drops (`0 -> 0`), ruling out page-side drag state lock (Hypotheses 2 & 3).
- **D1 Diagnostics & WebContent Recovery:**
  - Added `Sources/WebBox/Services/DragDiagnostics.swift` (`#if DEBUG` `os_log` `com.webbox`/`drag` + `WEBBOX_DRAG_DIAG=1` stderr mirroring; zero drag overhead in Release) and `docs/testpages/drop.html` local drop test page.
  - Added `webViewWebContentProcessDidTerminate(_:)` with crash-loop guard (max 3 reloads / 30s) and `os_log` error logging on both `InstanceWebController` and `InAppTabWebController` (`Sources/WebBox/Services/WebSessionManager.swift`).
- **D2 Fix (Zero KVO Churn, Preserves v1.0.9 / v1.0.10 / v1.0.11):**
  - `WebHostWrapperNSView` (`Sources/WebBox/UI/WebContainerView.swift`): switched child `WebBoxWKWebView`s to manual frame layout (`translatesAutoresizingMaskIntoConstraints = true`, `clipsToBounds = true`), keeping `active.frame = bounds` and parking every hidden sibling off-screen (`(-max(10_000, w+2_000), -max(10_000, h+2_000))`) in `attach(webView:)` and `layout()` — **zero `addSubview`/`removeFromSuperview` churn on switch**.
  - Added `WebBoxWKWebView.ensureDragRegistrationIfNeeded()` and explicit `translatesAutoresizingMaskIntoConstraints = true` + `isHidden = false` in `DetachedInstanceWindow.init` (`Sources/WebBox/Services/WebSessionManager.swift`).
  - Unregistered default drag types from decorative `NSImageView`s in `ToastOverlayNSView` (`ToastOverlayView.swift`) and `InAppTabPillNSView` (`InAppBrowserOverlay.swift`).
- **Verification Results:**
  - Release build (`swift build -c release` + `./build_webbox.sh`): 0 errors, 0 new Swift warnings, Universal `x86_64 + arm64`, `codesign --verify --deep --strict` PASS, `--print-user-agents` PASS.
  - Automated D2 suite on `127.0.0.1/drop.html`: **50/50 consecutive CoreDrag drops PASS** (`0` hidden-view interceptions, `0` decorative `NSImageView` drag views), covering A→B→A, 36 account switches, multi-tab In-App Browser (split & fullOverlay), Split View, Detach/Reattach (active & parked inactive), Sidebar compact/expanded/hidden, window resize, drag-out & ESC cancel, toast mid-drag/auto-dismiss/click-dismiss, WebView click-through (v1.0.10), WebContent SIGKILL recovery, and sidebar drag-to-reorder (`A,B,C -> B,C,A`).
  - Isolated Release v1.0.13 60-min idle soak (after 33 sidebar switches, window hidden):
    - `heap NSKeyValueDependency`: `T=0m: 4,300` (`3,034` core) → `T=60.4m: 4,277` (`3,015` core, delta `-23`; midpoint run `T=30.5m` delta `-25`) — **zero KVO leak**.
    - Hidden idle CPU: `0.05%` (`T=0m`), `0.017%` (`T=30.5m`), `0.033%` (`T=60.4m`, 60-min avg `0.044%`, RSS `15.9 MB` — well under `≤ 0.5%`).
    - Post-60.4m unhide drops: **4/4 PASS** (`A: 2→3`, `B: 1→2`, `C: 1→2`, `A_again: 3→4`).
  - Installed `/Applications/WebBox.app` v1.0.13 (Build 14) on iMac; live app launched cleanly (`Zalo — Cá nhân – chat.zalo.me`, no real chats modified).

### Earlier Milestones (v1.0.9 – v1.0.12)
1. **v1.0.12 (`38890db`)** — Dynamic Safari/Chrome/iOS User-Agent resolution (`--print-user-agents` guard, resolved Gmail banner).
2. **v1.0.11 (`5970ef3`)** — Dedicated AppKit `ToastOverlayView` with ID-guarded timer.
3. **v1.0.10 (`c0ad7a3`)** — `HideableHostingView` + off-screen parking for hidden overlays.
4. **v1.0.9 (`af14de7` / `54317e5`)** — Guarded hidden spinners & eliminated AppKit subview churn KVO leak.

## Next Steps
- Owner decides when to tag `v1.0.13` and publish GitHub Release (no tag/release created).
- Owner can optionally do a quick real-world spot check dropping a file into Gmail Draft or Zalo Cloud của tôi (no files dropped into real chats during automated testing).
- On MacBook (`hunglexuan`), `git pull --ff-only` and `./build_webbox.sh` when ready.
