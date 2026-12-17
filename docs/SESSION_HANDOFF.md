# WebBox — Session Handoff

- **Updated:** 2026-12-17 08:25 +07:00
- **Machine:** `hunglx` (iMac, macOS 27.2.1 build 26B131, arm64, Swift 6.4.2 CLT)
- **Branch / Version:** `main`, v1.0.12 (Build 13), installed at `/Applications/WebBox.app` (Universal Binary `x86_64 + arm64`, live PID `31850`)
- **Remotes:** Forgejo `origin` (`git@git.spmph.edu.vn:apps/webbox.git`) and GitHub `github` (`git@github.com:hungmtuci/WebBox.git`)

## Completed Work

### 5. Dynamic Version-Accurate User-Agent & Gmail Banner Fix (`docs/WORK_ORDER_2026-12-17_outdated-user-agent.md`) — v1.0.12 (Build 13)
- **Root cause:** `UserAgentPreset.resolvedUserAgent` in `Sources/WebBox/Models/WebAppModels.swift` hardcoded Safari `17.6` / Chrome `131` / iOS `17_6`, causing Gmail to display the blue *"This browser version is no longer supported"* banner on macOS 27.2.1 with Safari 27.2.
- **Item 1 — Dynamic User-Agent resolution (`SystemUserAgentResolver`):**
  - Reads installed Safari `CFBundleShortVersionString` from `/Applications/Safari.app/Contents/Info.plist`, falling back to `/System/Cryptexes/App/System/Applications/Safari.app/Contents/Info.plist`, then `ProcessInfo.operatingSystemVersion`.
  - Reads installed Chrome major version from `/Applications/Google Chrome.app/Contents/Info.plist` (fallback constant `159`).
  - Derives `mobileIOS` from the same detected Safari `major.minor` (`iPhone OS <major>_<minor>`, `Version/<major>.<minor>`).
  - Caches all resolved strings once per launch (`SystemUserAgentResolver.current`, zero file I/O per WebView) behind the existing `UserAgentPreset.resolvedUserAgent(customValue:)` API; leaves `custom` preset untouched.
  - For `safariMac` (and empty `custom`), sets `WKWebViewConfiguration.applicationNameForUserAgent = "Version/<major.minor> Safari/605.1.15"` and leaves `wkWebView.customUserAgent = nil` across both `InstanceWebController` and `InAppTabWebController` (`WebSessionManager.swift`), so WebKit emits the native platform prefix and propagates it to OAuth popups automatically.
  - Updated `ContextMediaHelper.swift` to fall back to `UserAgentPreset.safariMac.resolvedUserAgent(customValue: "")` when `webView.customUserAgent` is `nil`.
- **Item 2 — Regression guard & Release v1.0.12:**
  - Added headless CLI flag `--print-user-agents` in `WebBoxMain.swift`: prints all presets and exits non-zero if `safariMac` major < installed Safari major (or Chrome/iOS/custom checks fail).
  - Updated `build_webbox.sh` (`VERSION=1.0.12`, `BUILD_NUMBER=13`) to run `"$BIN_PATH" --print-user-agents` automatically and document the release checklist (`run --print-user-agents before tagging`) in both `build_webbox.sh` and `README.md`; updated fallback version in `UpdateCheckerService.swift`.
- **Verified on live `/Applications/WebBox.app` v1.0.12 (Build 13):**
  - Release build: `0` Swift source warnings; `--print-user-agents` **PASS** (`Safari 27.2`, `Chrome 159`, `iOS 27.2`).
  - Web Inspector `navigator.userAgent` in **Gmail (`mail.google.com`)**: `"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Safari/605.1.15"`.
  - Web Inspector `navigator.userAgent` in **WebBox In-App Browser tab (`www.google.com`)**: identical Safari `27.2` string.
  - Gmail reloaded cleanly with **zero** unsupported-browser banner; **Zalo**, **Messenger**, and **Telegram** all loaded and stayed signed in.
  - Published tag & GitHub Release `v1.0.12` (`WebBox-Installer-v1.0.12.dmg` + `WebBox-v1.0.12-macOS.zip`).

### Earlier Milestones (v1.0.9 – v1.0.11)
1. **T1 (`5970ef3`, v1.0.11)** — Dedicated AppKit `ToastOverlayView` with ID-guarded timer (20/20 cycles PASS, 60 s idle CPU `0.117%`).
2. **Hotfix (`c0ad7a3`, v1.0.10)** — `HideableHostingView` + off-screen parking so hidden overlays never intercept `WKWebView` clicks/drops.
3. **W2 (`af14de7`, v1.0.9)** — Guarded hidden spinners (`0.150%` idle CPU, `0` display links).
4. **W1 (`54317e5`)** — Eliminated AppKit subview churn KVO leak (`+2,102` → `+435`).

## Next Steps
- On MacBook (`hunglexuan`), pull `main` or use in-app **Check for Updates (`⌘U`)** to upgrade to `v1.0.12`.
- Optional future cleanup: inspect why docked Web Inspector renders blank inside `WebHostWrapperNSView` (setting `WebKit2InspectorStartsAttached = false` opens Web Inspector cleanly in a detached window).
