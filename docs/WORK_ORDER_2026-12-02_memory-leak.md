# Work order — WebBox KVO/memory growth in the UI process (2026-12-02)

Reviewer: Claude (independent verifier). Implementer: Antigravity.
Baseline: `main@4dcf3c2` (v1.0.8), installed on iMac, uptime 16 days.

## Evidence (iMac, UI process only — WebContent processes excluded)
- `footprint`: **248 MB**, of which **Malloc Small 190 MB**.
- `heap <pid> -s` (top classes):
  - `NSKeyValueDependency` 715,105 (22.9 MB) + `NSKeyValueDependencyContext` 704,882 (22.6 MB)
  - `__NSMallocBlock__` 706,634 (33.9 MB) + `__NSExactBlockVariable__` 704,964 (33.8 MB)
  - → ~113 MB of KVO dependency records + blocks, ~1:1:1:1 → one leaked registration per event.
- Still growing while idle: `NSKeyValueDependency` 715,105 → 715,171 in ~10 min (≈ 6–7/min idle; faster when switching accounts/tabs).
- `leaks`: only 8.5 KB true leaks (CoreDisplay image data) → the growth is *reachable* registrations, not orphaned memory.
- WebBox's own KVO (`webView.observe` ×8 in `WebSessionManager.swift`, `download.progress.observe`) is torn down correctly, so the source is most likely a KVO/binding created repeatedly by AppKit on behalf of SwiftUI (toolbar items, `NSViewRepresentable` re-attach, `HSplitView`, `List` selection, `.help` tooltips, `NSHostingView` re-creation…).

## W1 — fix(ui): find and stop the repeated KVO dependency registration (P0)
1. Reproduce with allocation history:
   `MallocStackLogging=1 /Applications/WebBox.app/Contents/MacOS/WebBox` (or Instruments → Allocations, "Record reference counts" off, filter `NSKeyValueDependency`).
   Then `heap <pid> -addresses NSKeyValueDependency | head` and `malloc_history <pid> <address>` on several addresses to get the creating stack. Record the top WebBox/SwiftUI frames in the report.
2. Drive the suspected trigger with a script (e.g. switch accounts ⌘1/⌘2 100×, toggle sidebar compact 50×, open/close in-app tab 50×, idle 10 min) and count `NSKeyValueDependency` before/after each phase to isolate which action leaks.
3. Fix at the source (examples, depending on what step 1 shows): keep a stable identity for toolbar items / representables instead of recreating them, avoid rebuilding `HSplitView`/`NavigationSplitView` subtrees on each state change, remove `.id(...)` churn, ensure `HostedWebViewContainer.updateNSView` does not re-add constraints/views when nothing changed, replace repeated `.help()` on rapidly rebuilt views.
- Accept: after the 3-phase script, `NSKeyValueDependency` count grows **< 500** total (vs proportional growth now); 60 min idle shows **no growth**; UI-process `footprint` after 1 h of normal use stays < 120 MB. Report counts per phase before/after.

## W2 — chore: idle CPU check
During this review the UI process showed transient 4–15 % CPU with a live `CVDisplayLink` thread while nothing was visibly animating; a later 6 s sample showed 0–2.8 %. After W1, sample 60 s idle with the main window visible, minimized and hidden (`sample <pid> 10`): if a display link / animation keeps running while idle (indeterminate `ProgressView`, `.animation` on progress bars of background accounts, hibernated placeholder), stop it when not visible. Accept: idle average ≤ 0.5 %.

## Verification to report
Commit hashes; per-phase `NSKeyValueDependency` counts before → after; `footprint` after 1 h; idle CPU; `swift build -c release` clean. Manual smoke: switch accounts, hibernate/wake, detach window, split view, in-app browser tabs, downloads, context menu on images, export dedicated .app.

## Git
`~/Documents/antigravity/scripts/git-sync.sh "<conventional message>"` (Forgejo `origin`/`forgejo`), then push GitHub remote (`github` or `origin` — check `git remote -v`), verify HEAD == both remotes. Bump to 1.0.9 only after W1 is verified; no tag/release unless asked. Update `docs/SESSION_HANDOFF.md`.
