# Arubaito

A shift-schedule and pay-calculator app for part-time workers in Japan,
built with SwiftUI + SwiftData (iOS 17+). Modelled on the feature set of
"Shift Manager / Shift Schedule Pay Calculator", with a cleaner UI and one
feature that app doesn't have: a **student visa hours guard**.

## Features

- **Month calendar** — custom grid with colour-coded shift chips (time or
  workplace name), today highlight, swipe / arrows to change month, tap a
  day to see its shifts.
- **Shifts** — add/edit/delete, 15-minute time steps, break minutes, memo,
  overnight shifts (end time earlier than start = ends next day).
- **Workplaces** — name, hourly wage (¥), colour palette + custom colour,
  per-workplace night-premium toggle.
- **Pay calculation** — (duration − break) × hourly wage, plus Japan's
  statutory **+25% late-night premium for 22:00–05:00** when enabled.
  Breaks are deducted proportionally across day/night minutes.
- **Monthly summary** — expected pay, total hours, shift count, in a
  gradient header that follows the displayed month.
- **Analytics** — income-by-workplace bar chart (Swift Charts), hours per
  workplace, last-6-months pay trend.
- **Student hours guard** — weekly paid-hours ring against a configurable
  limit (default **28h**; **break mode 40h** toggle for school holidays),
  with orange/red warnings as you approach or pass the limit.
- **Settings** — week start day, currency symbol (¥/$/€/৳), show time on
  calendar, student-limit options.
- **Widgets** — small/medium home-screen widget with this month's pay,
  today's shift and the next shift. Data is shared through an App Group
  (`group.com.showrov.arubaito`) snapshot written by the app.

No ads, no subscription, no account. All data stays on the phone (SwiftData).

## Building an IPA without a Mac (GitHub Actions)

The Xcode project is generated from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen), so no `.xcodeproj` is
committed.

1. Create a GitHub repository and push this folder to it
   (branch `main`). A free private repo works.
2. The **Build unsigned IPA** workflow runs automatically on push
   (or start it manually from the Actions tab → *Run workflow*).
3. When it finishes, open the run and download the
   **Arubaito-unsigned-ipa** artifact. Inside is `Arubaito-unsigned.ipa`.

## Installing on your iPhone (sideloading)

The IPA from CI is **unsigned** — iOS will not install it directly.
Re-sign it with your own Apple ID using one of:

- **AltStore** (altstore.io) — install AltServer on a computer, then
  AltStore on the iPhone, and open the `.ipa` with AltStore.
- **SideStore** (sidestore.io) — on-device alternative; follow its setup
  guide, then import the `.ipa`.

Honest limitations of a free Apple ID:

- Apps expire after **7 days** and must be refreshed (AltStore/SideStore
  can auto-refresh on your home Wi-Fi).
- Max **3 sideloaded apps** at a time.
- App Groups (used by the widget) may be stripped when re-signing with a
  free Apple ID, in which case the widget shows zeros while the app itself
  works normally. A paid Apple Developer account ($99/year) removes the
  7-day limit and enables App Groups and App Store distribution.

## Opening in Xcode (if you get a Mac)

```sh
brew install xcodegen
xcodegen generate
open Arubaito.xcodeproj
```

Then select your team under *Signing & Capabilities* for both targets
(the widget's bundle ID must stay `com.showrov.arubaito.widget`, i.e.
app ID + `.widget`), keep the App Group entitlement on both, and run.

## Project layout

```
Arubaito/            main app (Models, Services, Views)
ArubaitoWidget/      WidgetKit extension
Shared/              App Group snapshot shared by app + widget
project.yml          XcodeGen spec (generates Arubaito.xcodeproj)
.github/workflows/   CI: build unsigned IPA on a macOS runner
```

## Notes

- App icon slots are declared in `Assets.xcassets` but no artwork is
  included yet — drop a 1024×1024 PNG into the AppIcon set (and the smaller
  sizes, or let Xcode generate them from the 1024) before a public release.
- The student-hours guard is a reminder, not legal advice — always check
  your own visa conditions.
