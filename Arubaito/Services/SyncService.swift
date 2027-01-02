import Foundation
import SwiftData
import UIKit

/// Whole-account sync to Supabase `public.app_data` (one JSON payload
/// row per user, RLS own-row). Local-first: sync is manual or on
/// sign-in, failures only change the status line, never block the app.
/// Payslip photos sync compressed (max 1200px, JPEG 0.6, ~200-400KB
/// each, base64 in the payload; skipped if over ~1.5MB encoded).
/// The Google Maps API key setting is not synced.
@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    @Published private(set) var statusText: String = ""
    @Published private(set) var isSyncing = false

    private var context: ModelContext { ArubaitoModelContainer.shared.mainContext }
    private var auth: AuthService { AuthService.shared }

    private init() {}

    // MARK: Entry points

    /// On sign-in: upload if this phone has data, else restore.
    func onSignIn() async {
        let hasLocal = ((try? context.fetchCount(FetchDescriptor<Shift>())) ?? 0) > 0
            || ((try? context.fetchCount(FetchDescriptor<Workplace>())) ?? 0) > 0
        if hasLocal {
            await upload()
        } else {
            await download(restore: true, quietIfEmpty: true)
        }
    }

    func syncNow() {
        Task { await upload() }
    }

    func restoreFromServer() {
        Task { await download(restore: true, quietIfEmpty: false) }
    }

    // MARK: Upload / download

    private func upload() async {
        guard !isSyncing else { return }
        guard let token = await auth.validAccessToken(),
              let userID = await auth.currentUserID(),
              let base = URL(string: auth.supabaseURL) else {
            statusText = "Sign in first to sync."
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        statusText = "Syncing…"
        do {
            let payload = try exportPayload()
            let body = UpsertBody(user_id: userID, payload: payload,
                                  updated_at: ISO8601DateFormatter().string(from: Date()))
            var request = URLRequest(url: base.appendingPathComponent("rest/v1/app_data"))
            request.httpMethod = "POST"
            request.setValue(auth.anonKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("resolution=merge-duplicates,return=minimal",
                             forHTTPHeaderField: "Prefer")
            request.httpBody = try JSONEncoder().encode(body)
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            statusText = (200...299).contains(code)
                ? "Synced \(Self.timeText())."
                : "Sync failed (server \(code)). Data is safe on this phone."
        } catch {
            statusText = "Sync failed — check your connection. Data is safe on this phone."
        }
    }

    private func download(restore: Bool, quietIfEmpty: Bool) async {
        guard !isSyncing else { return }
        guard let token = await auth.validAccessToken(),
              let base = URL(string: auth.supabaseURL) else {
            statusText = "Sign in first to sync."
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        statusText = "Checking server…"
        do {
            var components = URLComponents(
                url: base.appendingPathComponent("rest/v1/app_data"),
                resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "select", value: "payload,updated_at")
            ]
            guard let url = components?.url else { return }
            var request = URLRequest(url: url)
            request.setValue(auth.anonKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                statusText = "Restore failed (server \(code))."
                return
            }
            let rows = try JSONDecoder().decode([Row].self, from: data)
            guard let payload = rows.first?.payload else {
                statusText = quietIfEmpty
                    ? "Signed in. Nothing on the server yet."
                    : "Nothing saved on the server yet."
                return
            }
            if restore {
                try importPayload(payload)
                statusText = "Restored from server \(Self.timeText())."
            }
        } catch {
            statusText = "Restore failed — check your connection."
        }
    }

    private static func timeText() -> String {
        Date().formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: Payload DTOs (mirror every model field)

    private struct UpsertBody: Encodable {
        var user_id: String
        var payload: Payload
        var updated_at: String
    }
    private struct Row: Decodable {
        var payload: Payload
        var updated_at: String?
    }

    struct Payload: Codable {
        var version: Int = 1
        var workplaces: [WorkplaceDTO] = []
        var wageRates: [WageRateDTO] = []
        var deductions: [DeductionDTO] = []
        var shifts: [ShiftDTO] = []
        var bonuses: [BonusDTO] = []
        var dayEntries: [DayEntryDTO] = []
        var favorites: [FavoriteDTO] = []
        var payslips: [PayslipDTO] = []
        var settings: [String: String] = [:]
    }

    struct WorkplaceDTO: Codable {
        var id: UUID; var name: String; var hourlyWage: Double
        var colorHex: String; var nightPremiumEnabled: Bool; var createdAt: Date
        var payTypeRaw: String; var dailyWage: Double; var monthlyWage: Double
        var closingDay: Int; var payMonthOffset: Int; var payday: Int
        var holidayAdjustmentRaw: String
        var transportPerShift: Double; var transportPerMonth: Double
        var nightPremiumRate: Double; var overtimeEnabled: Bool; var overtimeRate: Double
        var holidayPremiumEnabled: Bool; var holidayPremiumRate: Double
        var calcUnitMinutes: Int; var roundingRaw: String
        var workStation: String; var travelMinutes: Int; var bufferMinutes: Int
        var payslipAdjustmentFactor: Double?
        var payslipAdjustmentSamples: Int?
    }
    struct WageRateDTO: Codable {
        var id: UUID; var amount: Double; var effectiveFrom: Date; var workplaceID: UUID?
    }
    struct DeductionDTO: Codable {
        var id: UUID; var name: String; var amount: Double; var workplaceID: UUID?
    }
    struct ShiftDTO: Codable {
        var id: UUID; var start: Date; var end: Date; var breakMinutes: Int
        var memo: String; var workplaceID: UUID?
        var isPaidLeave: Bool; var adjustmentAmount: Double
        var manualPayEnabled: Bool; var manualPay: Double; var labelRaw: String
        var spotName: String; var spotAmount: Double
    }
    struct BonusDTO: Codable {
        var id: UUID; var date: Date; var amount: Double; var title: String
        var workplaceID: UUID?
    }
    struct DayEntryDTO: Codable {
        var id: UUID; var date: Date; var title: String; var kindRaw: String
        var start: Date?; var end: Date?; var colorHex: String
    }
    struct FavoriteDTO: Codable {
        var id: UUID; var name: String
        var startHour: Int; var startMinute: Int; var endHour: Int; var endMinute: Int
        var breakMinutes: Int; var labelRaw: String; var workplaceID: UUID?
        var createdAt: Date
    }
    struct PayslipDTO: Codable {
        var id: UUID; var monthKey: String; var workplaceName: String
        var ocrText: String; var netAmount: Double; var grossAmount: Double
        var expectedAmount: Double; var createdAt: Date
        // Optional for payloads written by older builds.
        var photoBase64: String?
        var basicPay: Double?; var nightPay: Double?; var overtimePay: Double?
        var transportPay: Double?; var taxAmount: Double?
        var workHours: Double?; var hourlyWageFound: Double?
        var analysisJSON: String?
        // "supabase" | "drive"; optional for older payloads.
        var storageLocationRaw: String?
        var driveFileID: String?
        var driveFileName: String?
    }

    /// Downscale + recompress a payslip photo for sync. Returns nil
    /// when missing or still too large after compression.
    static func compressedPhotoBase64(_ data: Data?) -> String? {
        guard let data, let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1200
        let longest = max(image.size.width, image.size.height)
        var output = image
        if longest > maxSide {
            let scale = maxSide / longest
            let size = CGSize(width: image.size.width * scale,
                              height: image.size.height * scale)
            output = UIGraphicsImageRenderer(size: size).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        guard let jpeg = output.jpegData(compressionQuality: 0.6) else { return nil }
        let encoded = jpeg.base64EncodedString()
        // ~1.5MB encoded cap keeps the whole payload reasonable.
        return encoded.count <= 1_500_000 ? encoded : nil
    }

    // MARK: Export

    private func exportPayload() throws -> Payload {
        var payload = Payload()
        payload.workplaces = try context.fetch(FetchDescriptor<Workplace>()).map { w in
            WorkplaceDTO(
                id: w.id, name: w.name, hourlyWage: w.hourlyWage, colorHex: w.colorHex,
                nightPremiumEnabled: w.nightPremiumEnabled, createdAt: w.createdAt,
                payTypeRaw: w.payTypeRaw, dailyWage: w.dailyWage, monthlyWage: w.monthlyWage,
                closingDay: w.closingDay, payMonthOffset: w.payMonthOffset, payday: w.payday,
                holidayAdjustmentRaw: w.holidayAdjustmentRaw,
                transportPerShift: w.transportPerShift, transportPerMonth: w.transportPerMonth,
                nightPremiumRate: w.nightPremiumRate, overtimeEnabled: w.overtimeEnabled,
                overtimeRate: w.overtimeRate, holidayPremiumEnabled: w.holidayPremiumEnabled,
                holidayPremiumRate: w.holidayPremiumRate, calcUnitMinutes: w.calcUnitMinutes,
                roundingRaw: w.roundingRaw, workStation: w.workStation,
                travelMinutes: w.travelMinutes, bufferMinutes: w.bufferMinutes,
                payslipAdjustmentFactor: w.payslipAdjustmentFactor,
                payslipAdjustmentSamples: w.payslipAdjustmentSamples)
        }
        payload.wageRates = try context.fetch(FetchDescriptor<WageRate>()).map {
            WageRateDTO(id: $0.id, amount: $0.amount, effectiveFrom: $0.effectiveFrom,
                        workplaceID: $0.workplace?.id)
        }
        payload.deductions = try context.fetch(FetchDescriptor<Deduction>()).map {
            DeductionDTO(id: $0.id, name: $0.name, amount: $0.amount,
                         workplaceID: $0.workplace?.id)
        }
        payload.shifts = try context.fetch(FetchDescriptor<Shift>()).map { s in
            ShiftDTO(id: s.id, start: s.start, end: s.end, breakMinutes: s.breakMinutes,
                     memo: s.memo, workplaceID: s.workplace?.id,
                     isPaidLeave: s.isPaidLeave, adjustmentAmount: s.adjustmentAmount,
                     manualPayEnabled: s.manualPayEnabled, manualPay: s.manualPay,
                     labelRaw: s.labelRaw, spotName: s.spotName, spotAmount: s.spotAmount)
        }
        payload.bonuses = try context.fetch(FetchDescriptor<BonusEntry>()).map {
            BonusDTO(id: $0.id, date: $0.date, amount: $0.amount, title: $0.title,
                     workplaceID: $0.workplace?.id)
        }
        payload.dayEntries = try context.fetch(FetchDescriptor<DayEntry>()).map {
            DayEntryDTO(id: $0.id, date: $0.date, title: $0.title, kindRaw: $0.kindRaw,
                        start: $0.start, end: $0.end, colorHex: $0.colorHex)
        }
        payload.favorites = try context.fetch(FetchDescriptor<FavoriteShift>()).map { f in
            FavoriteDTO(id: f.id, name: f.name, startHour: f.startHour,
                        startMinute: f.startMinute, endHour: f.endHour,
                        endMinute: f.endMinute, breakMinutes: f.breakMinutes,
                        labelRaw: f.labelRaw, workplaceID: f.workplace?.id,
                        createdAt: f.createdAt)
        }
        payload.payslips = try context.fetch(FetchDescriptor<PayslipRecord>()).map { p in
            PayslipDTO(id: p.id, monthKey: p.monthKey, workplaceName: p.workplaceName,
                       ocrText: p.ocrText, netAmount: p.netAmount,
                       grossAmount: p.grossAmount, expectedAmount: p.expectedAmount,
                       createdAt: p.createdAt,
                       // Drive-stored photos stay in the user's
                       // Drive; only metadata syncs here.
                       photoBase64: p.isDriveStored
                           ? nil : Self.compressedPhotoBase64(p.photoData),
                       basicPay: p.basicPay, nightPay: p.nightPay,
                       overtimePay: p.overtimePay, transportPay: p.transportPay,
                       taxAmount: p.taxAmount, workHours: p.workHours,
                       hourlyWageFound: p.hourlyWageFound,
                       analysisJSON: p.analysisJSON,
                       storageLocationRaw: p.storageLocationRaw,
                       driveFileID: p.driveFileID,
                       driveFileName: p.driveFileName)
        }
        payload.settings = Self.exportSettings()
        return payload
    }

    // MARK: Import (replaces local data, preserving IDs)

    private func importPayload(_ payload: Payload) throws {
        // Delete children before workplaces (cascade would also work,
        // explicit order keeps nullify relationships from lingering).
        for item in try context.fetch(FetchDescriptor<PayslipRecord>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<FavoriteShift>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<DayEntry>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<BonusEntry>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<Shift>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<WageRate>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<Deduction>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<Workplace>()) { context.delete(item) }
        try context.save()

        var places: [UUID: Workplace] = [:]
        for dto in payload.workplaces {
            let w = Workplace(name: dto.name, hourlyWage: dto.hourlyWage,
                              colorHex: dto.colorHex,
                              nightPremiumEnabled: dto.nightPremiumEnabled)
            w.id = dto.id
            w.createdAt = dto.createdAt
            w.payTypeRaw = dto.payTypeRaw; w.dailyWage = dto.dailyWage
            w.monthlyWage = dto.monthlyWage; w.closingDay = dto.closingDay
            w.payMonthOffset = dto.payMonthOffset; w.payday = dto.payday
            w.holidayAdjustmentRaw = dto.holidayAdjustmentRaw
            w.transportPerShift = dto.transportPerShift
            w.transportPerMonth = dto.transportPerMonth
            w.nightPremiumRate = dto.nightPremiumRate
            w.overtimeEnabled = dto.overtimeEnabled; w.overtimeRate = dto.overtimeRate
            w.holidayPremiumEnabled = dto.holidayPremiumEnabled
            w.holidayPremiumRate = dto.holidayPremiumRate
            w.calcUnitMinutes = dto.calcUnitMinutes; w.roundingRaw = dto.roundingRaw
            w.workStation = dto.workStation; w.travelMinutes = dto.travelMinutes
            w.bufferMinutes = dto.bufferMinutes
            w.payslipAdjustmentFactor = dto.payslipAdjustmentFactor ?? 1
            w.payslipAdjustmentSamples = dto.payslipAdjustmentSamples ?? 0
            context.insert(w)
            places[dto.id] = w
        }
        for dto in payload.wageRates {
            let rate = WageRate(amount: dto.amount, effectiveFrom: dto.effectiveFrom,
                                workplace: dto.workplaceID.flatMap { places[$0] })
            rate.id = dto.id
            context.insert(rate)
        }
        for dto in payload.deductions {
            let deduction = Deduction(name: dto.name, amount: dto.amount,
                                      workplace: dto.workplaceID.flatMap { places[$0] })
            deduction.id = dto.id
            context.insert(deduction)
        }
        for dto in payload.shifts {
            let shift = Shift(start: dto.start, end: dto.end,
                              breakMinutes: dto.breakMinutes, memo: dto.memo,
                              workplace: dto.workplaceID.flatMap { places[$0] })
            shift.id = dto.id
            shift.isPaidLeave = dto.isPaidLeave
            shift.adjustmentAmount = dto.adjustmentAmount
            shift.manualPayEnabled = dto.manualPayEnabled
            shift.manualPay = dto.manualPay
            shift.labelRaw = dto.labelRaw
            shift.spotName = dto.spotName
            shift.spotAmount = dto.spotAmount
            context.insert(shift)
        }
        for dto in payload.bonuses {
            let bonus = BonusEntry(date: dto.date, amount: dto.amount, title: dto.title,
                                   workplace: dto.workplaceID.flatMap { places[$0] })
            bonus.id = dto.id
            context.insert(bonus)
        }
        for dto in payload.dayEntries {
            let entry = DayEntry(date: dto.date, title: dto.title,
                                 kind: DayEntryKind(rawValue: dto.kindRaw) ?? .plan,
                                 start: dto.start, end: dto.end, colorHex: dto.colorHex)
            entry.id = dto.id
            context.insert(entry)
        }
        for dto in payload.favorites {
            let favorite = FavoriteShift(
                name: dto.name, startHour: dto.startHour, startMinute: dto.startMinute,
                endHour: dto.endHour, endMinute: dto.endMinute,
                breakMinutes: dto.breakMinutes,
                label: ShiftLabel(rawValue: dto.labelRaw) ?? .none,
                workplace: dto.workplaceID.flatMap { places[$0] })
            favorite.id = dto.id
            favorite.createdAt = dto.createdAt
            context.insert(favorite)
        }
        for dto in payload.payslips {
            let record = PayslipRecord(
                monthKey: dto.monthKey, workplaceName: dto.workplaceName,
                photoData: dto.photoBase64.flatMap { Data(base64Encoded: $0) },
                ocrText: dto.ocrText, netAmount: dto.netAmount,
                grossAmount: dto.grossAmount, expectedAmount: dto.expectedAmount)
            record.id = dto.id
            record.createdAt = dto.createdAt
            record.basicPay = dto.basicPay ?? 0
            record.nightPay = dto.nightPay ?? 0
            record.overtimePay = dto.overtimePay ?? 0
            record.transportPay = dto.transportPay ?? 0
            record.taxAmount = dto.taxAmount ?? 0
            record.workHours = dto.workHours ?? 0
            record.hourlyWageFound = dto.hourlyWageFound ?? 0
            record.analysisJSON = dto.analysisJSON ?? ""
            record.storageLocationRaw = dto.storageLocationRaw ?? "supabase"
            record.driveFileID = dto.driveFileID ?? ""
            record.driveFileName = dto.driveFileName ?? ""
            context.insert(record)
        }
        try context.save()
        Self.importSettings(payload.settings)

        let shifts = (try? context.fetch(FetchDescriptor<Shift>())) ?? []
        let workplaces = (try? context.fetch(FetchDescriptor<Workplace>())) ?? []
        ReminderManager.reschedule(shifts: shifts, workplaces: workplaces)
    }

    // MARK: Settings (typed values as tagged strings)

    private static let settingKeys: [String] = [
        SettingsKey.weekStartDay, SettingsKey.currencySymbol,
        SettingsKey.showTimeOnCalendar, SettingsKey.studentGuardEnabled,
        SettingsKey.weeklyLimitHours, SettingsKey.breakModeEnabled,
        SettingsKey.theme, SettingsKey.calendarDisplayMode,
        SettingsKey.monthlyGoal, SettingsKey.shiftReminders,
        SettingsKey.paydayNotices, SettingsKey.tenkeyTimeInput,
        SettingsKey.spotBaitoEnabled, SettingsKey.showWorkedSplit,
        SettingsKey.language, SettingsKey.homeStation,
        SettingsKey.workDayReminder, SettingsKey.leaveHomeAlert
        // Deliberately excluded: Google Maps API key, onboarding flag,
        // duplicate-cleanup version.
    ]

    private static func exportSettings() -> [String: String] {
        var result: [String: String] = [:]
        let defaults = UserDefaults.standard
        for key in settingKeys {
            guard let value = defaults.object(forKey: key) else { continue }
            // NSNumber bridging makes Bool/number ambiguous; the
            // stored CF type tells a real Bool apart.
            if CFGetTypeID(value as AnyObject) == CFBooleanGetTypeID(),
               let bool = value as? Bool {
                result[key] = "b:\(bool)"
                continue
            }
            if let number = value as? NSNumber {
                result[key] = "d:\(number.doubleValue)"
            } else if let string = value as? String {
                result[key] = "s:\(string)"
            }
        }
        return result
    }

    private static func importSettings(_ settings: [String: String]) {
        let defaults = UserDefaults.standard
        for (key, tagged) in settings where settingKeys.contains(key) {
            guard tagged.count > 2 else { continue }
            let value = String(tagged.dropFirst(2))
            switch tagged.prefix(2) {
            case "b:": defaults.set(value == "true", forKey: key)
            case "d:": if let double = Double(value) { defaults.set(double, forKey: key) }
            case "s:": defaults.set(value, forKey: key)
            default: break
            }
        }
    }
}
