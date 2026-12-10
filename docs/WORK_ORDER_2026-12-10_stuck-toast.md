# Work order — WebBox toast never disappears (2026-12-10)

Reviewer: Claude (independent verifier). Implementer: Antigravity.
Baseline: `main@c0ad7a3` (v1.0.10, installed on iMac).

## Symptom (reported by owner, verified live)
After right-click → "Sao chép hình ảnh" in Zalo, the bottom toast "Đã sao chép hình ảnh vào Clipboard" stays on screen indefinitely (owner screenshot 2026-12-10).
Verified with the accessibility tree of the live window (`pid 17498`, window "Zalo — Cá nhân"): the `AXStaticText "Đã sao chép hình ảnh vào Clipboard"` is **still present in the view hierarchy** minutes later → not a stale-pixel artifact; SwiftUI still renders the toast.

## What the code does
- `WorkspaceStore.showToast` (`Services/WorkspaceStore.swift` ~L901) sets `activeToast` inside `withAnimation(.spring…)` and schedules a `Task` that after 2.8 s sets `activeToast = nil` inside `withAnimation(.easeOut)`.
- `MainWorkspaceView` (`UI/MainWorkspaceView.swift` ~L110) shows it in the root `ZStack` with `.transition(.move(edge: .bottom).combined(with: .opacity))`, `zIndex(30)`.
- Since v1.0.9/1.0.10 the content under it is AppKit (`PersistentHostingContainer`, `WorkspaceSplitContentNSView`, `HideableHostingView`, `CATransaction.setDisableActions`). Most likely cause: the animated **removal transition never completes** (or the body does not re-evaluate) above these AppKit hosts, so the view stays mounted. Confirm the real cause first — do not guess.

## T1 — fix(ui): toast must always dismiss (P0)
1. Reproduce: right-click image → Copy image in Zalo/Messenger; also trigger other toasts (zoom ⌘+/⌘-, hibernate, download complete with reveal button, export .app). Log `activeToast` changes (temporary `os_log`) to see whether the store clears it and whether `body` re-runs.
2. Fix at the root. Acceptable designs (pick the safest, record the decision):
   - drive dismissal from the view: `.task(id: toast.id) { sleep; store.dismissToast(id:) }` and render the toast without an animated *removal* transition (fade via `.opacity` on a persistent view instead of insert/remove), or
   - render toasts in a dedicated AppKit overlay (child `NSPanel`/layer-backed `NSView` with its own timer), consistent with the new AppKit hosts.
   Also add `dismissToast(id:)` so an old timer never clears a newer toast, and allow click-to-dismiss on every toast.
- Accept: each toast type above disappears within its duration ± 0.5 s, 20 times in a row, with the window focused, unfocused, and after switching accounts while a toast is visible; a second toast replaces the first and its timer restarts; AX tree no longer contains the toast text after dismissal (check with `cua-driver get_window_state` query or Accessibility Inspector). No regression of the v1.0.9 idle-CPU result (≤ 0.5 % idle, no lingering CVDisplayLink).

## Release & Git
Bump 1.0.11, `./build_webbox.sh`, install on iMac. `~/Documents/antigravity/scripts/git-sync.sh "fix(ui): …"` then push the GitHub remote, verify HEAD == both remotes. Update `docs/SESSION_HANDOFF.md`. No tag/release unless asked.
