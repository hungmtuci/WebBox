# WebBox — Session Handoff

- **Updated:** 2026-12-10 10:33 +07:00
- **Machine:** `hunglx` (iMac, macOS 27.2.1 build 26B131, arm64, Swift 6.4.2 CLT)
- **Branch / Version:** `main`, v1.0.11 (Build 12), installed at `/Applications/WebBox.app` (Universal Binary `x86_64 + arm64`, live PID `50091`)
- **Remotes:** Forgejo `origin` (`git@git.spmph.edu.vn:apps/webbox.git`) and GitHub `github` (`git@github.com:hungmtuci/WebBox.git`)

## Completed Work

### 4. T1 Stuck-Toast Fix (`docs/WORK_ORDER_2026-12-10_stuck-toast.md`) — v1.0.11 (Build 12)
- **Root cause (reproduced 5/5 under LaunchServices, proven via stack trace & 5/5 A/B test):**
  - `WorkspaceStore.showToast` / `dismissToast` mutated `@Published var activeToast` inside `withAnimation(.spring / .easeOut)`.
  - Because `WorkspaceStore` is an `ObservableObject` observed by multiple `NSHostingView` `GraphHost`s, `@Published`'s `willSet` invokes `ObservableObjectPublisher.send()` *before* writing the backing storage.
  - On macOS 27.2.1 (`26B131`) under LaunchServices, enqueueing a mismatched animation transaction inside `objectWillChange.send()` caused `SwiftUICore`'s `GraphHost.asyncTransaction(_:id:mutation:style:mayDeferUpdates:)` to call `GraphHost.flushTransactions()` synchronously *before* `activeToast` updated:
    1. On `showToast`: `MainWorkspaceView.body` evaluated synchronously with `activeToast == nil`; the `.spring` transaction remained pending.
    2. After 2.8 s on auto-dismiss (`withAnimation(.easeOut) { activeToast = nil }`): `GraphHost.flushTransactions()` flushed the stale `.spring` transaction while `activeToast` still held the toast (`ToastView.onAppear` mounted at T=2.8 s), then wrote `nil` without flushing `.easeOut`.
    3. Result: `store.activeToast == nil`, yet `AXStaticText` remained mounted in the view hierarchy and Accessibility tree indefinitely until an unrelated `WorkspaceStore` `@Published` mutation occurred.
- **Architectural decision & fix:**
  - Replaced the SwiftUI `ZStack` animated toast with a dedicated layer-backed AppKit overlay (`ToastOverlayView.swift`: `ToastOverlayCoordinator`, `ToastOverlayHostView`, `ToastOverlayNSView`, `ToastPillContainerView`), consistent with WebBox's AppKit host architecture.
  - Changed `WorkspaceStore.activeToast` from `@Published` to `private(set)` (zero `MainWorkspaceView.body` invalidation / zero SwiftUI `withAnimation` calls anywhere in the repo).
  - Replaced `Task` dismissal with an ID-guarded `DispatchWorkItem` timer + `dismissToast(id:)` so stale timers can never dismiss newer toasts; every toast (plain and download-reveal) supports click-to-dismiss, and hidden overlays clear label strings and return `nil` from `hitTest(_:)`.
- **Verified (Release Universal Binary, LaunchServices + live `/Applications/WebBox.app`):**
  - Hit-test regression (v1.0.10 guardrail): 36/36 idle points (`badHits=0`), center `WebBoxWKWebView` unblocked while toast visible, pill clickable (`ToastPillContainerView`).
  - All 5 toast types within `duration ± 0.5 s`: copy image `2.81 s`, zoom `2.80 s`, hibernate `2.82 s`, export `.app` `2.81 s`, download reveal `7.53 s` (expected `7.5 ± 0.5 s`).
  - Replacement + stale `dismissToast(id:)` guard: `aGone=true`, `bAliveAt3.30s=true`, dismissed at `2.82 s`.
  - Unfocused (switched to Finder): appeared & dismissed in `2.89 s`, stayed absent on refocus.
  - Account switch mid-toast: remained visible during switch, dismissed in `2.82 s`.
  - 20 consecutive full toast cycles: **20/20 PASS** (`[2.80 s, 2.89 s]`).
  - Live `cua-driver` verification on `/Applications/WebBox.app` v1.0.11 (`pid 50091`) + click-to-dismiss on plain & download `×` button: **0 AX matches** after dismissal; screenshots visually verified.
  - 60 s idle CPU on live v1.0.11 (`pid 50091`): **`0.117%`** (`cputime_delta=0.070 s / 60.02 s`, ≤ `0.5%` bar), **`SAMPLE_DISPLAYLINK_HITS=0`**.

### Earlier Milestones (v1.0.9 – v1.0.10)
1. **W1 (`54317e5`)** — Eliminated AppKit subview churn KVO leak (`+2,102` → `+435`).
2. **W2 (`af14de7`, v1.0.9)** — Guarded hidden spinners; verified 60 s idle CPU (`0.150%` visible, `0` display links).
3. **Hotfix (`c0ad7a3`, v1.0.10)** — `HideableHostingView` + off-screen parking so hidden `NSHostingView`s never intercept `WKWebView` clicks or drags.

## Next Steps
- Await owner / Claude independent verification on live `/Applications/WebBox.app` v1.0.11 before tagging or publishing a GitHub Release.
