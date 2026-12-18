# Work order 2026-12-18 — File drag & drop stops working after a while (WebBox 1.0.12)

Owner report (Vietnamese, paraphrased): right after launch, dragging a file from Finder into a chat
(Zalo/Gmail/Messenger) attaches it. After some time of use, drops are ignored; only quitting and
relaunching WebBox restores it.

Assigned to: Antigravity. Verifier: Claude.

## What Claude checked (2026-12-18, iMac, WebBox 1.0.12, pid 31911, up 2 h)

- WebBox has **no custom file-drop code**. File drops rely entirely on WKWebView's native
  drag destination plus each site's HTML5 drop handler. The only SwiftUI drop is the sidebar
  reorder (`MainWorkspaceView.swift:194-195`, `.draggable` / `.dropDestination(for: String.self)`).
- Auto-hibernate is off (`autoHibernateMinutes = 0`, all instances `keepAwakeInBackground = true`),
  so hibernate/wake is **not** the trigger.
- The live window has a single visible AXWebArea, so no stray visible web view sits on top.
- Recent view-hierarchy work that touches event routing:
  - 54317e5 / af14de7: web views kept in one `WebHostWrapperNSView` and toggled with `isHidden`
    (`WebContainerView.swift:22-76`); in-app browser views moved between hosts with
    `removeFromSuperview` / `addSubview`.
  - c0ad7a3 (1.0.10): `hitTest` overrides on `WebHostWrapperNSView`, `HideableHostingView`,
    `PersistentHostNSView`, `WorkspaceSplitContentNSView`; in-app host parked at (-10000,-10000).
  - 5970ef3 (1.0.11): new `ToastOverlayNSView` above the content.
  AppKit picks a drag destination from views that called `registerForDraggedTypes`, not from
  `hitTest`, so the 1.0.10 hit-test fix does **not** cover drags.
- Root cause is **not** proven. Do not guess — measure first.

## Hypotheses to test, in this order

1. **Stale drag destination after re-parenting/visibility toggling**: after switching accounts,
   opening/closing the in-app browser, split view, or a detached window, a different
   (hidden/offscreen/old) view — an `NSHostingView` that registered types for the sidebar
   `.dropDestination`, an in-app WKWebView, or the toast overlay — receives `draggingEntered`
   instead of the active WKWebView, or the active WKWebView lost its registered types.
2. **WebKit drag session stuck**: an earlier drag *out of* the page (dragging an image/text out of
   Zalo, an interrupted drag, a context menu / toast during a drag) leaves WebKit thinking a drag
   is in progress, and later drops are rejected until the page reloads.
3. **WebContent process terminated or suspended** (jetsam / memory pressure) with no
   `webViewWebContentProcessDidTerminate` handler: the page looks alive but drops go nowhere.
   There is currently no handler for this delegate method in the repo.

## D1 — Instrument and reproduce (required before any fix)

- Add a debug-only `DragDiagnostics` (behind `enableDeveloperExtras` or a `#if DEBUG` flag, off in
  release by default) that logs via `os_log` (subsystem `com.webbox`, category `drag`):
  - in `WebBoxWKWebView`: overrides of `draggingEntered`, `draggingUpdated` (throttled),
    `draggingExited`, `performDragOperation`, `concludeDragOperation` that log
    `ownerInstanceID`, `isHidden`, `window != nil`, returned operation, then call `super`;
  - on every `WebHostWrapperNSView.attach` and in-app host show/hide: the attached web view's
    `registeredDraggedTypes.count`, ancestors' `isHidden`, and frame;
  - `webViewWebContentProcessDidTerminate` (add it; log and auto-reload the instance).
- Reproduce **without touching real chats**: create a test instance pointing to a local page
  (e.g. `docs/testpages/drop.html` served by `python3 -m http.server` on 127.0.0.1) with a drop
  zone that prints file names. Then exercise: account switches (≥ 30), open/close in-app browser,
  split view on/off, detach/reattach window, drag an image *out* of the page and cancel, trigger a
  toast mid-drag, leave the app idle 60 min. After each step, drop a file onto the test page and
  note whether it arrives and which view logged `draggingEntered`.
- Record the exact step that breaks drops. Also check whether **⌘R (reload)** alone restores drops
  — this separates hypothesis 2/3 (page-side) from 1 (AppKit-side).

## D2 — Fix the proven cause

Fix only what D1 proves. Acceptable directions:
- AppKit side: make sure only the visible, active WKWebView is a drag destination — e.g. on hide,
  move inactive web views out of the window's drag path (detach to an off-window holder view, not
  just `isHidden`), and re-validate the active view's registration after `attach`; remove
  drag-type registration from overlays that never accept drops (toast overlay, hidden hosts).
- Page side: recover WebKit's drag state (reload is a last resort; prefer clearing state on
  `draggingExited` / `concludeDragOperation`), and handle WebContent termination with auto-reload.
- Keep the 1.0.10 click-through fix and the 0-churn view design (no new KVO growth).

## Acceptance (Claude will re-check)

- On the local test page: 50 consecutive drops succeed across the full D1 scenario list,
  including after 60 min idle and after ≥ 30 account switches.
- Real-world spot check on Zalo and Gmail compose: drop works after the same sequence
  (attach only to a draft/self-chat; never send).
- Sidebar drag-to-reorder still works; clicks still reach the web view; toasts still dismiss.
- No idle regression: idle CPU ≤ 0.5 % (window hidden) and `heap` count of
  `NSKeyValueDependency` stable over 30 min.
- Report names the root cause, the step that triggered it, and before/after evidence (logs).

## Release & git

- Bump to **1.0.13**, `./build_webbox.sh`, install on the iMac.
- `~/Documents/antigravity/scripts/git-sync.sh "fix(webview): ..."`, then `git push github main`,
  verify HEAD == origin/main == github/main. Update `docs/SESSION_HANDOFF.md`.
- No force-push, no tag, no GitHub Release.
