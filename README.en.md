# Codex Quota

The expanded panel also shows **added, modified and deleted source lines** across locally saved Codex projects, refreshed in the background every 10 seconds.

The first scan of each day counts today's existing non-merge commits, then saves the current working copies as the zero point. Later staged, unstaged and committed changes are measured as a net diff from that daily baseline. Old uncommitted work therefore does not reappear every morning. Uncommitted edits made before the first launch that day cannot be reconstructed. Dates use committer time in the selected time zone. Replacement lines are paired within each diff hunk; remaining lines count as additions or deletions. Shared repositories are deduplicated, registered worktrees are included, and new, unignored source files are included. Source and test files include blank lines and comments; docs, configuration, binaries and common build/dependency paths are excluded. These are project changes from all authors and tools, not Codex-only output. Hover text marks incomplete results when a directory is unavailable. Discovery uses Codex's local storage and may need updates when its format changes.

After building, run `"Codex Quota.app/Contents/MacOS/CodexQuota" --code-activity-test` for fixture tests or `--code-activity-scan` for a single read-only scan of linked projects.

[中文](README.md) · English

View your remaining Codex quota in the macOS menu bar and a floating desktop widget.

![Codex Quota interface](docs/images/codex-quota-preview-en.png)

## Requirements

- Apple Silicon (M-series) Mac running macOS 26 or later.
- Codex installed in the system Applications folder, with your account signed in.

## Download and launch (no build required)

Download the latest version directly: [Codex-Quota-latest-arm64.dmg](https://github.com/ccpua/codex-quota/releases/download/latest/Codex-Quota-latest-arm64.dmg):

1. Double-click the DMG.
2. Drag **Codex Quota.app** into your Applications folder.
3. Double-click **Codex Quota** to launch. Python and developer tools are not required.

If a DMG is not available, click **Code → Download ZIP** on this repository's page, extract it, and drag the included app into Applications.

This version has not been notarized by Apple. If macOS blocks the first launch because it cannot verify the developer, confirm that you downloaded it from this repository, then go to **System Settings → Privacy & Security → Open Anyway**. [Apple's instructions](https://support.apple.com/en-us/102445)

Hover over the capsule to see details, or drag it to move. Right-click to check for updates, change the language, appearance, or refresh interval, or quit.


## Utilities

Utilities offers Measure and Color Picker. Hover over either icon for details.

Click Measure under Utilities, then drag anywhere on screen. The tool uses a graphite control panel, coral crosshair anchors and an attached measurement readout.

- **Distance (L):** inspect distance and angle. Drag A / B to adjust endpoints, or drag the line/readout to move the measurement. Shift constrains drawing to 45° increments.
- **Size (R):** select a rectangle to inspect width × height. Drag inside the rectangle to move the whole selection, or drag any corner to resize; Shift constrains a new selection to a square.
- **New (N):** draw a new measurement. Esc cancels and restores the previous result; Esc again closes the tool.
- **Copy (C):** copy the result. Tab switches anchors; arrows nudge by one selected unit (Shift: ten). Drag the panel header to reposition it.

Switch `px` / `pt` for backing pixels or logical screen points. Cross-display distances use each display's scale; width and height are measured along horizontal and vertical segments from the first anchor. No screen recording permission is needed.

**Color Picker:** click the purple eyedropper icon to use the native macOS screen-sampling magnifier. After selecting a color, the result panel shows a swatch, HEX and RGB; click either value to copy. Use “Pick another color” to resample. Esc cancels sampling and restores the previous result. Values are converted to 8-bit sRGB.

**Password Generator:** Click the key in Utilities. Generate 1–20 passwords with 8–128 characters, selectable character classes, custom symbols, and exclusions. Results are shown in full and can be copied individually or together. No history is stored.

### Perpetual calendar

Click the calendar icon under Utilities to open a compact 344×448pt calendar. Browse 1900–2100 with Gregorian dates, Chinese lunar dates, the sexagenary year, zodiac and festivals. Click the month heading for a year/month picker, including direct year entry. Rounded controls change months, return to Today and close the window. Select a day for details; arrows move by day/week, Page Up / Page Down change months, and Home returns to today. Dates use the app's selected time zone.

The calendar includes mainland China's nationwide **2024–2027 holiday and make-up workday schedules**, transcribed from State Council General Office annual notices. “休 / 班” badges distinguish days off and compensatory workdays. Selecting a marked day shows its holiday span and duration. Other years retain Gregorian/lunar dates and festivals without inferring holiday schedules. Official source links and records are in `ChinaHolidaySchedule.swift`.

The 24 solar terms cover 1900–2100 using published UTC+08:00 civil dates. The offline tables come from the [Hong Kong Observatory](https://www.hko.gov.hk/tc/gts/time/conversion1_text.htm) for 1901–2100, supplemented by the Taipei Astronomical Museum for 1900 (source links in `SolarTermsData.swift`). Day cells prioritize solar terms, while the details show a separate term badge alongside holiday information; ordinary dates can show the next term. Tooltips retain lunar dates, festivals and make-up workday details. Refresh the tables with `python3 scripts/update-solar-terms.py`; the running app needs no network access.

Run `"Codex Quota.app/Contents/MacOS/CodexQuota" --calendar-test` to validate the calendar and render previews to `/private/tmp/codex-calendar-previews`.

## Restart AmneziaVPN when offline

On a detected outage, the app quits and reopens the running AmneziaVPN application, which is responsible for reconnecting its VPN. It skips recovery when connectivity is healthy, another system VPN is connected, or its status cannot be read. Attempts are at least 180 seconds apart. If AmneziaVPN is not running or does not quit, the restart is skipped. Results are recorded in `~/Library/Logs/CodexQuota/vpn-recovery.log`.

<details>
<summary>Optional: install from source</summary>

Run `zsh package_dmg.sh` to build separate `arm64` (Apple Silicon) and `x86_64` (Intel) disk images. The build targets macOS 13; Intel hardware and older macOS releases still need validation. Existing packages are not overwritten; set `CODEX_QUOTA_DIST_DIR` to choose an output directory.

Requires Python 3.8+ and Xcode Command Line Tools (install with `xcode-select --install`). Run these commands in the project folder:

```sh
zsh build.sh
python3 install.py
open "$HOME/Applications/Codex Quota.app"
```

</details>

[MIT License](LICENSE)
