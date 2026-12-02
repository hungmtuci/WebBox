# WebBox — Session Handoff

- **Updated:** 2026-12-02 12:46 +07:00
- **Machine:** `hunglx` (iMac, macOS 27.2.1 build 26B131, arm64, Swift 6.4.2 CLT)
- **Branch / Version:** `main`, v1.0.9 (Build 10), installed at `/Applications/WebBox.app` (Universal Binary `arm64 + x86_64`, live PID 12108)
- **Remotes:** Forgejo `origin` (`git@git.spmph.edu.vn:apps/webbox.git`) and GitHub `github` (`git@github.com:hungmtuci/WebBox.git`)

## Completed Work (`docs/WORK_ORDER_2026-12-02_memory-leak.md`)

1. **W1 (`54317e5`) — `fix(ui): eliminate AppKit subview churn causing KVO dependency leak`**
   - **Root cause verified via `MallocStackLogging=1` + `malloc_history` + `addSubview:` interposer:** 100% of growing `NSKeyValueDependency` / `NSKeyValueDependencyContext` / `__NSMallocBlock__` / `__NSExactBlockVariable__` allocations came from `reusableDependencyContextForKey ← NSDP_getComputedPropertyValue ← -[NSView _updateDragRegionForHiddenStateChange] ← -[NSView addSubview:]` whenever SwiftUI `DisplayList.ViewUpdater` or `NSTableView` tore down and re-created `_NSGraphicsView` / `CGDrawingView` / `NSVisualEffectView` / `_FocusRingView` subviews inside `MainWorkspaceView` and `InAppBrowserPaneView`.
   - **Fix:** Replaced dynamic `NavigationSplitView` / `List` / `HSplitView` / `.opacity(0)` / `.frame(width: 0)` subview teardown with persistent AppKit `NSView.isHidden` hosts (`PersistentHostingContainer`, `WorkspaceSplitContentNSView`), CALayer-backed `NativeProgressBarView` / `SelectionHighlightBackground` / `CompactActiveIndicatorView`, pooled AppKit tab pills (`PooledInAppTabStripNSView`), bounded in-app `InAppTabWebController` pool (up to 2 per `profileID`, reset to `about:blank` on close), isolated toolbar items with explicit IDs, and instant sidebar toggles without `withAnimation`.
   - **Measured 3-phase + idle benchmark (plain `swift build -c release`, 0 Swift warnings):**
     - Baseline v1.0.8 (`4dcf3c2`): T0 `2,335` → P1 switch×100 `+347` → P2 compact×50 `+315` → P3 in-app×50 (50/50) `+1,440` → P4 idle 60s `+0` (**total `+2,102` KVO / `+1,181` Ctx**, `60 → 74 MB`).
     - After W1 (`54317e5`): T0 `2,681` → P1 switch×100 **`+35`** (`+6` Ctx) → P2 compact×50 **`+0`** → P3 in-app×50 (50/50) **`+400`** (`+180` Ctx) → P4 idle 60s **`+0`** (**total `+435` KVO < 500 Accept**, `61 → 70 MB`).

2. **W2 — `chore(idle): guard hidden spinners, verify idle CPU, bump WebBox to 1.0.9`**
   - Sampled 60s idle CPU + `sample <pid> 10` across all 3 window states (`0` `CVDisplayLink` / `CADisplayLink` / animation hits):
     - Visible: **`0.150%`** (`0.090s / 60.01s`, `61 MB`)
     - Minimized: **`0.033%`** (`0.020s / 60.00s`)
     - Hidden: **`0.017%`** (`0.010s / 60.01s`)
     - (Note: an earlier pass during a transient host `DISPATCH_MEMORYPRESSURE_WARN` triggered WebKit's SharedWorker exit/respawn loop with 0 WebBox frames; re-verified cleanly once host pressure cleared.)
   - Added `WorkspaceLayoutModel.shared.isMainWindowVisible` tracked via `NSWindowDelegate` / `NSApplicationDelegate` so sidebar update `ProgressView()` stops whenever minimized/hidden/closed.
   - Bumped `1.0.8 (9)` → `1.0.9 (10)` in `build_webbox.sh` and `UpdateCheckerService.swift`; built Universal Binary via `./build_webbox.sh` and deployed `/Applications/WebBox.app` (no git tag / GitHub Release created).
   - Live smoke tested v1.0.9 (PID 12108): account switching (`⌘1–⌘3`), compact/hidden sidebar (`⌘⌥S`, `⌘\`), in-app browser open/close, and AX presence of split screen, downloads, external browser, dedicated app, and settings controls.

## Open / Next Steps
- Re-check live `/Applications/WebBox.app` (PID 12108) `footprint` and `NSKeyValueDependency` count after extended idle/usage (≥ 1h recommended by work order).
- Manual owner smoke for interactive-only flows (file download save sheet, right-click image context menu, standalone `.app` export) if desired.
