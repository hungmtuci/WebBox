# Work order — Gmail shows "This browser version is no longer supported" (WebBox)

Repo: `~/dev/webbox` (branch `main`). Remotes are listed by `git remote -v`; push to every one of them. Never force-push.

## Symptom
Gmail inside WebBox shows the blue banner "This browser version is no longer supported. Please upgrade to a supported browser." Other Google sites may degrade the same way (fallback to basic UI, blocked sign-in).

## Verified root cause (Claude, 2026-12-17)
- Every WebBox web app (Zalo, Messenger, Telegram, Gmail) uses the `safariMac` preset. `UserAgentPreset.resolvedUserAgent` in `Sources/WebBox/Models/WebAppModels.swift` (~L111) hardcodes:
  - `safariMac` → `Version/17.6 Safari/605.1.15` (Safari 17.6, released mid-2024)
  - `chromeMac` → `Chrome/131.0.0.0` (also stale)
  - `mobileIOS` → `iPhone OS 17_6 … Version/17.6`
- The Mac actually runs macOS 27.2 with Safari 27.2. Gmail supports only recent browser versions, so it flags "Safari 17.6" as unsupported. The web engine itself is current: only the string we send is old.
- The UA is applied in `WebSessionManager.swift` at ~L1500 (`wv.customUserAgent = instance.resolvedUserAgent`) and ~L1940 (popup/browser tab), and in `CatalogSheetView.swift` ~L532 for HTTP requests.

## Item 1 — Version-accurate user agents that never go stale
1. **Safari preset.** Build the UA from the real system instead of a literal string:
   - Read `CFBundleShortVersionString` from `/Applications/Safari.app/Contents/Info.plist`. If that is missing, use `/System/Cryptexes/App/System/Applications/Safari.app`. If both are missing, derive the major version from `ProcessInfo.operatingSystemVersion` (since macOS 26 the Safari major equals the macOS major).
   - Produce `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/<major.minor> Safari/605.1.15`. Keep the frozen `10_15_7` / `605.1.15` tokens; real Safari sends them too.
   - Better still, where possible: leave `customUserAgent` nil and set `WKWebViewConfiguration.applicationNameForUserAgent = "Version/<v> Safari/605.1.15"`, so WebKit generates the platform part itself. Use this path for the `safariMac` preset, and verify that `navigator.userAgent` in the page equals the string real Safari 27.2 sends.
2. **Chrome preset.** If `/Applications/Google Chrome.app` exists, read its `CFBundleShortVersionString` major version and emit `Chrome/<major>.0.0.0`. Otherwise use a constant that is refreshed every release (see Item 2). Note: a Chrome UA on WebKit makes some Google sites serve Chrome-only code paths; keep Safari as the default.
3. **iOS preset.** Use the same detected major version (`iPhone OS <major>_<minor>`, `Version/<major.minor>`).
4. Compute the strings once per launch and cache them (no file I/O per web view). Expose them through the same `resolvedUserAgent(customValue:)` API so callers do not change. Leave the `custom` preset untouched.
5. **Migration.** Existing instances keep their preset (all are `safariMac`), so they pick up the new string automatically. Web views already open must be recreated or reloaded with the new UA on first launch after the update.

## Item 2 — Guard against regression
- Add a tiny test, or a `--print-user-agents` CLI flag, that prints all presets and fails if the Safari major version in the UA is lower than the installed Safari major version.
- Add a release-checklist line to `build_webbox.sh` or the README: "run `--print-user-agents` before tagging".

## Verification (paste the outputs)
1. `./build_webbox.sh` builds with zero new warnings. Install it and relaunch.
2. In Gmail (and in the WebBox browser tab), run `navigator.userAgent` through the inspector (developer extras is already a preference). It must contain `Version/27.2 Safari/605.1.15`.
3. The blue "browser version is no longer supported" banner is gone after a reload. Attach a screenshot. Also check that Zalo, Messenger and Telegram still load and stay signed in.
4. Bump the version: patch version up from the current one (latest commit is v1.0.11). Commit as `fix(webview): derive user-agent from installed Safari version (v1.0.12)`, then push to all remotes. Show `git log -1 --oneline` and `git ls-remote <remote> main` for each remote.
5. Update `docs/SESSION_HANDOFF.md` and `~/Documents/antigravity/.agents/handoffs/LAST_SESSION.md` (zero secrets).

## Report to the owner (plain Vietnamese)
What changed for the user, the screenshot of Gmail without the banner, and anything not verified.
