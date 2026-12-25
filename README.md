# Arubaito

A shift-schedule and pay-calculator app for part-time workers in Japan,
built with SwiftUI + SwiftData (iOS 17+). Modelled on the feature set of
"Shift Manager / Shift Schedule Pay Calculator", with a cleaner UI and one
feature that app doesn't have: a **student visa hours guard**.

## Features

Modelled on the Japanese "シフマネ" (Shift Manager) feature set, with a
cleaner, more modern UI — and everything the reference locks behind
premium is free. No ads, no subscription, no account; all data stays on
the phone (SwiftData). **English by default, with a simple Bangla (বাংলা)
option in Settings** that switches the whole UI at runtime.

- **Calendar** — month grid with Japanese national holidays (red, named),
  colour-coded shift chips or dots (display mode setting), label colours,
  swipe/arrows to change month, haptics, gradient summary header with
  worked vs scheduled split, and a **+ add menu**: shift, quick add,
  recurring shift, bonus/allowance, plan, day memo.
- **Shifts** — add/edit/delete, 15-minute steps or tenkey numeric entry,
  break, memo, overnight, label (Early/Mid/Late/Night/Help/Training),
  paid leave (有給), per-shift allowance/deduction (±), manual pay
  override, spot baito (no workplace, name + amount), save as favorite.
- **Quick add** — favorite shift templates + recent-shift history,
  one tap to add to the selected day.
- **Recurring shifts** — weekly weekday pattern over a date range.
- **Workplaces** — hourly / daily / monthly-salary pay types; closing day
  (締め日), pay-month offset, payday, holiday adjustment (previous/next
  business day) with computed next payday + covered period; transport
  allowance per shift and per month; monthly deductions (天引き);
  night/overtime/holiday premium toggles and rates; calculation unit
  (1/5/10/15 min) and sub-yen rounding; **raise history** (wage effective
  from a date — shifts use the rate in effect on their date).
- **Pay calculation** — base pay plus stacking premiums: late-night
  22:00–05:00 (+25% default), overtime over 8h/day (+25%), national
  holiday (+35%); monthly salary, transport, bonuses and deductions are
  folded into monthly totals.
- **Salary tab** — month/year toggle, animated income-goal ring,
  worked vs scheduled split bar, per-workplace breakdown with
  closing/payday info, upcoming paydays.
- **Analytics** — Summary, **income-wall simulation** (壁シミュ: annual
  projection vs ¥1.03M / ¥1.06M / ¥1.30M with remaining headroom), Income
  detail, and Work (hours, work days, night hours) tabs with animated
  Swift Charts.
- **Student hours guard** — weekly paid-hours ring against a configurable
  limit (default **28h**; **break mode 40h**), orange/red warnings.
- **Settings & tools** — language (English/বাংলা), theme colours, calendar
  display mode, week start, currency, monthly goal, tenkey input, spot
  baito toggle, shift-reminder and payday notifications (local), shift
  list, work-hours summary, calculator (電卓), CSV export via share sheet,
  re-runnable onboarding. Text follows iOS Dynamic Type.
- **Onboarding** — 5-step first-launch setup (welcome, theme, calendar
  style, basics, first workplace — skippable).
- **Widgets** — small/medium home-screen widget with this month's pay,
  today's shift and the next shift, via an App Group
  (`group.com.showrov.arubaito`) snapshot.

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
