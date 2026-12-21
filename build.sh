#!/bin/zsh
set -eu
cd "${0:A:h}"
app="${CODEX_QUOTA_APP_PATH:-Codex Quota.app}"
arch="${CODEX_QUOTA_ARCH:-$(uname -m)}"
case "$arch" in arm64|x86_64) ;; *) print -u2 "Unsupported architecture: $arch"; exit 1 ;; esac
minimum_macos="13.0"
mkdir -p "$app/Contents/MacOS" build-cache
swiftc -target "${arch}-apple-macos${minimum_macos}" main.swift PasswordGenerator.swift PasswordTool.swift PasswordToolTests.swift Preferences.swift QuotaView.swift HoverSurface.swift HoverGeometry.swift FloatingEffects.swift ScreenRuler.swift ScreenRulerTests.swift ColorPicker.swift ColorPickerTests.swift Notepad.swift NotepadPreview.swift Updater.swift Preview.swift CodeActivity.swift CodeActivityTests.swift TokenUsage.swift TokenUsageTests.swift VPNRecovery.swift VPNRecoveryTests.swift PerpetualCalendar.swift PerpetualCalendarTests.swift ChinaHolidaySchedule.swift SolarTerms.swift SolarTermsData.swift -o "$app/Contents/MacOS/CodexQuota" -framework AppKit -framework WebKit -lsqlite3 -module-cache-path build-cache -O
if [[ -e "$app/Contents/MacOS/CodexQuotaWatcher" ]]; then
  unlink "$app/Contents/MacOS/CodexQuotaWatcher"
fi
mkdir -p "$app/Contents/Resources"
cp Assets/github-mark.svg "$app/Contents/Resources/GitHubMark.svg"
cp Assets/OCTICONS-LICENSE.txt "$app/Contents/Resources/OCTICONS-LICENSE.txt"
cp Assets/Utilities/*.svg "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/Notepad"
cp Assets/Notepad/* "$app/Contents/Resources/Notepad/"
swiftc IconRenderer.swift -o /private/tmp/codex-quota-icon-renderer -framework AppKit -module-cache-path build-cache -O
/private/tmp/codex-quota-icon-renderer icon.svg "$app/Contents/Resources/AppIcon.png"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
