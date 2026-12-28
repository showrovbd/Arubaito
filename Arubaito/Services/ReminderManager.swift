import Foundation
import UIKit
import UserNotifications

/// All local reminders for Arubaito: work-day, leave-home (commute),
/// legacy 1-hour-before shift reminders, and payday notices.
///
/// This is the ONLY scheduler. The old `NotificationManager` in
/// WageCalculator.swift now forwards here, and every reschedule first
/// removes all pending requests owned by this manager (ids prefixed
/// `reminder-`, plus the legacy `shift-` / `payday-` prefixes), so
/// reminders can never double up.
///
/// Scheduling rules (notifications are always in English):
/// - Work-day: 10:00 on the shift day when the shift starts after
///   10:00. Shifts starting at or before 10:00 would already be
///   under way by then, so those remind at 20:00 the day before
///   ("Work tomorrow: ...") instead. One notification per shift;
///   paid-leave shifts are skipped. If the fire time is already past
///   (shift added late) that reminder is skipped, never fired late.
/// - Leave-home: 10 minutes before leave-by, where
///   leaveBy = shiftStart - travelMinutes - bufferMinutes.
///   Only when the commute is fully set: workplace travelMinutes > 0,
///   workplace workStation non-empty, and a home station in Settings.
///   Tapping it opens Google Maps transit directions
///   (home station -> work station) via `NotificationDelegate`.
/// - Shift (legacy toggle): 1 hour before start.
/// - Payday: 09:00 on the next payday per workplace
///   (`PaydayCalculator.nextPayday`, holiday-adjusted as configured).
/// - At most the 60 nearest upcoming reminders are kept pending
///   (iOS itself caps pending notifications at 64).
///
/// Call `reschedule` after any shift/workplace/settings change.
/// It reads SwiftData models, so call it on the main thread.
enum ReminderManager {

    // MARK: - Settings keys
    //
    // String literals on purpose: the parent may mirror these into
    // `SettingsKey` in ArubaitoApp.swift, but the stored values must
    // stay exactly these strings.
    static let homeStationKey = "settings.homeStation"
    static let workDayReminderKey = "settings.workDayReminder"
    static let leaveHomeAlertKey = "settings.leaveHomeAlert"

    /// userInfo key carrying the Google Maps transit URL (String)
    /// on leave-home notifications.
    static let mapsURLUserInfoKey = "mapsURL"

    /// Notification id prefix owned by this manager. Legacy prefixes
    /// from the old NotificationManager are cleared too.
    private static let idPrefix = "reminder-"
    private static let legacyPrefixes = ["shift-", "payday-"]

    /// iOS keeps at most 64 pending notifications; stay under it.
    private static let maxPending = 60

    /// Minutes before leave-by that the leave-home alert fires.
    static let leaveHomeLeadMinutes = 10

    struct Settings {
        var workDayReminder: Bool = false
        var leaveHomeAlert: Bool = false
        /// Legacy "1 hour before" toggle (SettingsKey.shiftReminders).
        var shiftReminders: Bool = false
        var paydayNotices: Bool = false
        var homeStation: String = ""
        var currencySymbol: String = "¥"
    }

    /// Settings as currently stored in UserDefaults. New toggles
    /// default to off, like the existing ones: turning one on in
    /// Settings is what requests notification authorization.
    static func currentSettings() -> Settings {
        let defaults = UserDefaults.standard
        return Settings(
            workDayReminder: defaults.bool(forKey: workDayReminderKey),
            leaveHomeAlert: defaults.bool(forKey: leaveHomeAlertKey),
            shiftReminders: defaults.bool(forKey: SettingsKey.shiftReminders),
            paydayNotices: defaults.bool(forKey: SettingsKey.paydayNotices),
            homeStation: defaults.string(forKey: homeStationKey) ?? "",
            currencySymbol: defaults.string(forKey: SettingsKey.currencySymbol) ?? "¥")
    }

    static func requestAuthorization() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    // MARK: - Test notifications (Menu -> Notifications)

    /// Schedule a one-off test notification a few seconds out so
    /// Showrov can verify delivery. Ids use a `test-` prefix, NOT
    /// `reminder-`, so `reschedule` never clears them. Requests
    /// authorization first; completion reports whether it was
    /// granted (false = notifications are off for the app).
    static func scheduleTestNotification(
        id: String, title: String, body: String,
        delaySeconds: TimeInterval,
        userInfo: [String: Any] = [:],
        completion: @escaping (Bool) -> Void
    ) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.userInfo = userInfo
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, delaySeconds), repeats: false)
            center.add(UNNotificationRequest(
                identifier: "test-\(id)", content: content, trigger: trigger)) { error in
                DispatchQueue.main.async { completion(error == nil) }
            }
        }
    }

    // MARK: - Pure helpers (also for the widget snapshot)

    /// When to leave home for a shift, or nil when no commute travel
    /// time is set on the workplace. Pure: reads plain values only,
    /// creates no model objects. Station names are NOT checked here —
    /// a leave-by time is useful on a widget even before stations
    /// are filled in; the leave-home notification additionally
    /// requires both station names (see `hasCommute`).
    static func leaveBy(shift: Shift, workplace: Workplace?) -> Date? {
        guard let workplace else { return nil }
        return leaveBy(start: shift.start,
                       travelMinutes: workplace.travelMinutes,
                       bufferMinutes: workplace.bufferMinutes)
    }

    static func leaveBy(start: Date, travelMinutes: Int, bufferMinutes: Int) -> Date? {
        guard travelMinutes > 0 else { return nil }
        let minutes = travelMinutes + max(0, bufferMinutes)
        return start.addingTimeInterval(-Double(minutes) * 60)
    }

    /// True when a leave-home alert can be scheduled for this
    /// workplace: travel time set and both station names present.
    static func hasCommute(workplace: Workplace?, homeStation: String) -> Bool {
        guard let workplace, workplace.travelMinutes > 0 else { return false }
        return !homeStation.trimmingCharacters(in: .whitespaces).isEmpty
            && !workplace.workStation.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Google Maps transit directions URL, station names
    /// percent-encoded. Nil when either station is blank.
    static func mapsURL(homeStation: String, workStation: String) -> URL? {
        let home = TransitService.stationAddress(homeStation)
        let work = TransitService.stationAddress(workStation)
        guard !home.isEmpty, !work.isEmpty else { return nil }
        // urlQueryAllowed still permits &, = and +, which would break
        // the query if a station name contained them.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        guard let origin = home.addingPercentEncoding(withAllowedCharacters: allowed),
              let destination = work.addingPercentEncoding(withAllowedCharacters: allowed)
        else { return nil }
        return URL(string: "https://www.google.com/maps/dir/?api=1"
            + "&origin=\(origin)&destination=\(destination)&travelmode=transit")
    }

    // MARK: - Rescheduling

    /// Rebuild every pending reminder from the current shifts,
    /// workplaces and settings. Safe to call often (after each save):
    /// our old pending requests are removed first, and if calls
    /// overlap only the latest one is applied.
    static func reschedule(shifts: [Shift], workplaces: [Workplace],
                           settings: Settings, refreshWeather: Bool = true) {
        // Weather goes into work-day / leave-home bodies. Schedule
        // now with the cache, then if a fresh forecast lands,
        // reschedule once so bodies pick it up.
        if refreshWeather, WeatherService.cacheIsStale {
            Task { @MainActor in
                if await WeatherService.shared.refreshIfNeeded() {
                    reschedule(shifts: shifts, workplaces: workplaces,
                               settings: settings, refreshWeather: false)
                }
            }
        }
        // Build all content now, on the caller's thread: the pending-
        // requests callback below runs on a background queue and must
        // not touch SwiftData models.
        let candidates = makeCandidates(shifts: shifts, workplaces: workplaces,
                                        settings: settings, now: Date())
            .sorted { $0.fire < $1.fire }
            .prefix(maxPending)
            .map(\.request)

        generationLock.lock()
        generation += 1
        let thisGeneration = generation
        generationLock.unlock()

        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            // A newer reschedule superseded this one; let it win so
            // stale requests are never re-added after its cleanup.
            generationLock.lock()
            let isLatest = generation == thisGeneration
            generationLock.unlock()
            guard isLatest else { return }

            let ours = pending.map(\.identifier).filter { id in
                id.hasPrefix(idPrefix)
                    || legacyPrefixes.contains { id.hasPrefix($0) }
            }
            center.removePendingNotificationRequests(withIdentifiers: ours)
            for request in candidates {
                center.add(request)
            }
        }
    }

    /// Convenience using the settings stored in UserDefaults — the
    /// one call to make after shift/workplace changes.
    static func reschedule(shifts: [Shift], workplaces: [Workplace]) {
        reschedule(shifts: shifts, workplaces: workplaces,
                   settings: currentSettings())
    }

    /// Diagnostic for Settings: how many auto reminders are
    /// actually pending in iOS, and when the next one fires.
    /// (Test notifications use a different prefix and are excluded.)
    static func pendingDiagnostic(
        completion: @escaping (_ count: Int, _ nextFire: Date?, _ nextTitle: String?) -> Void
    ) {
        UNUserNotificationCenter.current().getPendingNotificationRequests { pending in
            let ours = pending.filter { $0.identifier.hasPrefix(idPrefix) }
            var next: (Date, String)?
            for request in ours {
                if let trigger = request.trigger as? UNCalendarNotificationTrigger,
                   let fire = trigger.nextTriggerDate() {
                    if next == nil || fire < next!.0 {
                        next = (fire, request.content.title)
                    }
                }
            }
            DispatchQueue.main.async {
                completion(ours.count, next?.0, next?.1)
            }
        }
    }

    private static var generation = 0
    private static let generationLock = NSLock()

    // MARK: - Candidate building

    private struct Candidate {
        let fire: Date
        let request: UNNotificationRequest
    }

    private static func makeCandidates(shifts: [Shift], workplaces: [Workplace],
                                       settings: Settings, now: Date) -> [Candidate] {
        var result: [Candidate] = []
        let cal = Calendar.current
        let homeStation = settings.homeStation
            .trimmingCharacters(in: .whitespaces)

        let upcoming = shifts
            .filter { $0.end > now && !$0.isPaidLeave }
            .sorted { $0.start < $1.start }

        for shift in upcoming {
            if settings.workDayReminder,
               let candidate = workDayCandidate(shift: shift, settings: settings,
                                                cal: cal, now: now) {
                result.append(candidate)
            }
            if settings.leaveHomeAlert,
               let candidate = leaveHomeCandidate(shift: shift,
                                                  homeStation: homeStation,
                                                  now: now) {
                result.append(candidate)
            }
            if settings.shiftReminders {
                let fire = shift.start.addingTimeInterval(-3600)
                if fire > now {
                    result.append(candidate(
                        id: "\(idPrefix)shift1h-\(shift.id.uuidString)",
                        title: "Shift in 1 hour",
                        body: "\(shift.displayName) · \(hhmm(shift.start))-\(hhmm(shift.end))",
                        fire: fire, cal: cal))
                }
            }
        }

        if settings.paydayNotices {
            for place in workplaces {
                let info = PaydayCalculator.nextPayday(for: place, from: now)
                guard let fire = cal.date(bySettingHour: 9, minute: 0,
                                          second: 0, of: info.payday),
                      fire > now else { continue }
                result.append(candidate(
                    id: "\(idPrefix)payday-\(place.id.uuidString)",
                    title: "Payday — \(place.name)",
                    body: PaydayCalculator.describe(info, symbol: settings.currencySymbol),
                    fire: fire, cal: cal))
            }
        }
        return result
    }

    private static func workDayCandidate(shift: Shift, settings: Settings,
                                         cal: Calendar, now: Date) -> Candidate? {
        guard let tenAM = cal.date(bySettingHour: 10, minute: 0,
                                   second: 0, of: shift.start) else { return nil }
        let fire: Date
        let dayWord: String
        if shift.start > tenAM {
            fire = tenAM
            dayWord = "today"
        } else {
            // Starts at/before 10:00: remind the evening before.
            guard let previousDay = cal.date(byAdding: .day, value: -1,
                                             to: shift.start),
                  let evening = cal.date(bySettingHour: 20, minute: 0,
                                         second: 0, of: previousDay)
            else { return nil }
            fire = evening
            dayWord = "tomorrow"
        }
        guard fire > now else { return nil }

        var body = "\(shift.displayName) \(hhmm(shift.start))-\(hhmm(shift.end))"
        if let pay = expectedPay(shift: shift), pay > 0 {
            body += ", expected \(MoneyFormatter.string(pay, symbol: settings.currencySymbol))"
        }
        if let weather = WeatherService.cachedDay(for: shift.start) {
            body += ". \(weather.notificationText)"
        }
        return candidate(
            id: "\(idPrefix)workday-\(shift.id.uuidString)",
            title: "Work \(dayWord)",
            body: "Work \(dayWord): \(body)",
            fire: fire, cal: cal)
    }

    private static func leaveHomeCandidate(shift: Shift, homeStation: String,
                                           now: Date) -> Candidate? {
        let workplace = shift.workplace
        guard let workplace,
              !homeStation.isEmpty,
              !workplace.workStation.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        let workStation = workplace.workStation
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Real-time Google Maps plan when cached (API key set);
        // otherwise travel-minutes fallback (needs travelMinutes > 0).
        let plan = TransitService.cachedPlan(shiftID: shift.id,
                                             shiftStart: shift.start,
                                             workStation: workStation,
                                             bufferMinutes: workplace.bufferMinutes)
        guard let leaveByDate = plan?.leaveBy
                ?? leaveBy(shift: shift, workplace: workplace)
        else { return nil }
        let fire = leaveByDate.addingTimeInterval(-Double(leaveHomeLeadMinutes) * 60)
        guard fire > now else { return nil }

        var userInfo: [String: Any] = ["shiftID": shift.id.uuidString]
        if let url = mapsURL(homeStation: homeStation, workStation: workStation) {
            userInfo[mapsURLUserInfoKey] = url.absoluteString
        }
        var body: String
        if let plan {
            body = "\(plan.summary) for \(workplace.name) "
                + "(shift \(hhmm(shift.start)))"
        } else {
            body = "Leave by \(hhmm(leaveByDate)) — train from \(homeStation) "
                + "to \(workStation) for \(workplace.name) "
                + "(shift \(hhmm(shift.start)))"
        }
        if let weather = WeatherService.cachedDay(for: shift.start) {
            body += ". \(weather.notificationText)"
        }
        return candidate(
            id: "\(idPrefix)leave-\(shift.id.uuidString)",
            title: "Leave home soon",
            body: body,
            fire: fire, cal: Calendar.current, userInfo: userInfo)
    }

    /// Expected pay for one shift via the pure calculator — never
    /// builds a draft @Model. Nil for monthly-salary workplaces,
    /// whose pay is not per-shift (shiftPay would return transport
    /// only, which would read as the whole expected pay).
    private static func expectedPay(shift: Shift) -> Double? {
        if shift.manualPayEnabled {
            return shift.manualPay + shift.adjustmentAmount
        }
        guard let workplace = shift.workplace else {
            return shift.spotAmount + shift.adjustmentAmount
        }
        guard workplace.payType != .monthly else { return nil }
        return WageCalculator.shiftPay(
            start: shift.start, end: shift.end,
            breakMinutes: shift.breakMinutes,
            isPaidLeave: shift.isPaidLeave, workplace: workplace)
            + shift.adjustmentAmount
    }

    private static func candidate(id: String, title: String, body: String,
                                  fire: Date, cal: Calendar,
                                  userInfo: [String: Any] = [:]) -> Candidate {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        let comps = cal.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps,
                                                    repeats: false)
        return Candidate(fire: fire,
                         request: UNNotificationRequest(identifier: id,
                                                        content: content,
                                                        trigger: trigger))
    }

    /// 24-hour "HH:mm" in local time, locale-independent.
    private static func hhmm(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }
}

/// Notification tap handling. Wire up once at app launch (parent, in
/// ArubaitoApp): `UNUserNotificationCenter.current().delegate =
/// NotificationDelegate.shared`.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    private override init() { super.init() }

    /// Show reminders as banners even while the app is foregrounded.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    /// Leave-home alerts carry a Google Maps transit URL; tapping
    /// the notification opens it (exact train times live there —
    /// iOS has no free JP transit timetable API).
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if let urlString = userInfo[ReminderManager.mapsURLUserInfoKey] as? String,
           let url = URL(string: urlString) {
            DispatchQueue.main.async {
                UIApplication.shared.open(url)
            }
        }
        completionHandler()
    }
}
