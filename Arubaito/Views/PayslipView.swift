import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import Vision

/// Payslip checker: pick salary month + workplace -> photo ->
/// OCR (Vision, Japanese+English) -> confirm net amount ->
/// compare with the app's expected salary for that month's
/// closing period -> save, choosing where the photo is kept
/// (Supabase sync or the user's Google Drive).
struct PayslipView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PayslipRecord.createdAt, order: .reverse)
    private var records: [PayslipRecord]
    @Query(sort: \Shift.start) private var shifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \BonusEntry.date) private var bonuses: [BonusEntry]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    @State private var pickerItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var draftImage: UIImage?
    @State private var ocrText = ""
    @State private var netText = ""
    @State private var grossAmount = 0.0
    @State private var salaryMonth = Calendar.current.component(.month, from: Date())
    @State private var salaryYear = Calendar.current.component(.year, from: Date())
    @State private var workplaceName = ""
    @State private var storageLocation = "supabase" // "supabase" | "drive"
    @State private var isReading = false
    @State private var isSaving = false
    @State private var saveStatus = ""
    @State private var viewing: PayslipRecord?
    @State private var editing: PayslipRecord?
    @State private var deleting: PayslipRecord?
    @State private var items = PayslipAnalyzer.Items()
    @State private var acceptWageUpdate = false

    /// First day of the chosen salary month. The salary month is
    /// the closing period ending in this month, per workplace
    /// (same rule as the Salary tab).
    private var monthDate: Date {
        Calendar.current.date(from: DateComponents(year: salaryYear,
                                                   month: salaryMonth, day: 1))
            ?? Calendar.current.startOfMonth(for: Date())
    }

    var body: some View {
        Form {
            Section(L.t("Check a payslip", "পে-স্লিপ চেক করো")) {
                MonthYearPicker(month: $salaryMonth, year: $salaryYear)
                if !workplaces.isEmpty {
                    Picker(L.t("Workplace", "কাজের জায়গা"), selection: $workplaceName) {
                        Text(L.t("All workplaces", "সব কাজের জায়গা")).tag("")
                        ForEach(workplaces) { place in
                            Text(place.name).tag(place.name)
                        }
                    }
                }
                periodInfoText
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(L.t("Choose payslip photo", "পে-স্লিপের ছবি বেছে নাও"),
                          systemImage: "photo")
                }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        showingCamera = true
                    } label: {
                        Label(L.t("Take photo", "ছবি তোলো"), systemImage: "camera")
                    }
                }
                if isReading {
                    HStack { ProgressView(); Text(L.t("Reading…", "পড়ছি…")) }
                }
                if let draftImage {
                    Image(uiImage: draftImage)
                        .resizable().scaledToFit()
                        .frame(maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if draftImage != nil {
                    HStack {
                        Text(L.t("Net pay (手取り)", "হাতে পাওয়া (手取り)"))
                        Spacer()
                        TextField("0", text: $netText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 130)
                    }
                    LabeledContent(L.t("App expected", "App-এর হিসাব"),
                                   value: MoneyFormatter.string(expectedAmount,
                                                                symbol: currencySymbol))
                    if let net = Double(netText.filter { $0.isNumber }) {
                        let diff = net - expectedAmount
                        LabeledContent(L.t("Difference", "পার্থক্য"),
                                       value: (diff >= 0 ? "+" : "")
                                           + MoneyFormatter.string(diff, symbol: currencySymbol))
                    }
                    analysisSection
                    storagePicker
                    if !saveStatus.isEmpty {
                        Text(saveStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            HStack { ProgressView()
                                Text(L.t("Saving…", "সেভ হচ্ছে…")) }
                        } else {
                            Label(L.t("Save payslip", "পে-স্লিপ সেভ করো"),
                                  systemImage: "tray.and.arrow.down")
                        }
                    }
                    .disabled(isSaving
                              || Double(netText.filter { $0.isNumber }) == nil)
                }
            }

            Section(L.t("Saved payslips", "সেভ করা পে-স্লিপ")) {
                if records.isEmpty {
                    Text(L.t("No payslips saved yet.", "এখনো কোনো পে-স্লিপ সেভ হয়নি।"))
                        .foregroundStyle(.secondary)
                }
                ForEach(records) { record in
                    Button { viewing = record } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(Self.monthTitle(record.monthKey))
                                    .font(.subheadline.weight(.semibold))
                                if !record.workplaceName.isEmpty {
                                    Text(record.workplaceName)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(MoneyFormatter.string(record.netAmount,
                                                           symbol: currencySymbol))
                                    .font(.subheadline.weight(.bold))
                            }
                            HStack(spacing: 6) {
                                Text(L.t("Expected \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol)) · diff \(record.difference >= 0 ? "+" : "")\(MoneyFormatter.string(record.difference, symbol: currencySymbol))",
                                         "হিসাব \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol)) · পার্থক্য \(record.difference >= 0 ? "+" : "")\(MoneyFormatter.string(record.difference, symbol: currencySymbol))"))
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Label(record.isDriveStored ? "Google Drive" : "Supabase",
                                      systemImage: record.isDriveStored
                                          ? "externaldrive" : "cloud")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { editing = record } label: {
                            Label(L.t("Edit", "এডিট করো"), systemImage: "pencil")
                        }
                        Button(role: .destructive) { deleting = record } label: {
                            Label(L.t("Delete", "মুছে ফেলো"), systemImage: "trash")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { deleting = record } label: {
                            Label(L.t("Delete", "মুছে ফেলো"), systemImage: "trash")
                        }
                        Button { editing = record } label: {
                            Label(L.t("Edit", "এডিট করো"), systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                }
                .onDelete { offsets in
                    for index in offsets { modelContext.delete(records[index]) }
                    try? modelContext.save()
                    SyncService.shared.syncNow()
                }
            }
        }
        .refPage()
        .navigationTitle(L.t("Payslips", "পে-স্লিপ"))
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await read(image)
                }
            }
        }
        .sheet(isPresented: $showingCamera) {
            CameraPicker { image in
                Task { await read(image) }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $viewing) { record in
            PayslipDetailView(record: record, currencySymbol: currencySymbol,
                              onEdit: {
                                  viewing = nil
                                  DispatchQueue.main.asyncAfter(
                                      deadline: .now() + 0.4) { editing = record }
                              },
                              onDelete: {
                                  viewing = nil
                                  DispatchQueue.main.asyncAfter(
                                      deadline: .now() + 0.4) { deleting = record }
                              })
        }
        .sheet(item: $editing) { record in
            PayslipEditView(record: record,
                            workplaceNames: workplaces.map(\.name)) { edit in
                try await applyEdit(edit, to: record)
            }
        }
        .confirmationDialog(
            L.t("Delete this payslip?", "এই পে-স্লিপটা মুছে ফেলবা?"),
            isPresented: Binding(get: { deleting != nil },
                                 set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible) {
            Button(L.t("Delete", "মুছে ফেলো"), role: .destructive) {
                if let record = deleting { delete(record) }
                deleting = nil
            }
            Button(L.t("Cancel", "বাতিল"), role: .cancel) { deleting = nil }
        } message: {
            Text(L.t("The saved record and photo are removed from this phone and the next sync. A copy already in Google Drive stays in Drive.",
                     "সেভ করা record আর ছবি এই phone থেকে মুছবে, পরের sync-এ server থেকেও। Google Drive-এ থাকা copy Drive-এই থাকবে।"))
        }
    }

    /// "2027-01" -> "Jan 2027" (falls back to the raw key).
    static func monthTitle(_ monthKey: String) -> String {
        let parts = monthKey.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]),
              let month = Int(parts[1]), (1...12).contains(month),
              let date = Calendar.current.date(
                  from: DateComponents(year: year, month: month, day: 1))
        else { return monthKey }
        return date.formatted(.dateTime.month(.abbreviated).year())
    }

    static func monthKey(year: Int, month: Int) -> String {
        String(format: "%04d-%02d", year, month)
    }

    @ViewBuilder
    private var storagePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.t("Save photo to", "ছবি কোথায় সেভ হবে"))
                .font(.subheadline.weight(.semibold))
            Picker(L.t("Save photo to", "ছবি কোথায় সেভ হবে"),
                   selection: $storageLocation) {
                Text("Supabase").tag("supabase")
                Text("Google Drive").tag("drive")
            }
            .pickerStyle(.segmented)
            Text(storageLocation == "drive"
                 ? L.t("Photo uploads to your Google Drive folder “Arubaito Payslips”. Only the amounts sync through Supabase.",
                       "ছবি তোমার Google Drive-এর “Arubaito Payslips” folder-এ উঠবে। Supabase দিয়ে শুধু হিসাব sync হবে।")
                 : L.t("Photo syncs compressed through Supabase (Tokyo server), under your Google login.",
                       "ছবি compressed হয়ে Supabase (Tokyo server) দিয়ে sync হবে, তোমার Google login-এর under-এ।"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Closing period + payday for the chosen month, derived from
    /// each workplace's closing day / pay month / payday /
    /// holiday rule — never hardcoded.
    @ViewBuilder
    private var periodInfoText: some View {
        let places = workplaces.filter {
            workplaceName.isEmpty || $0.name == workplaceName
        }
        if !places.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(places) { place in
                    let info = periodInfo(for: place, closingMonth: monthDate)
                    Text("\(place.name): \(PaydayCalculator.describe(info, symbol: currencySymbol))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func periodInfo(for place: Workplace,
                            closingMonth: Date) -> PaydayCalculator.PaydayInfo {
        let cal = Calendar.current
        let periodEnd = PaydayCalculator.closingDate(
            inMonthOf: closingMonth, closingDay: place.closingDay)
        let prevAnchor = cal.date(byAdding: .month, value: -1, to: periodEnd) ?? periodEnd
        let prevClosing = PaydayCalculator.closingDate(
            inMonthOf: prevAnchor, closingDay: place.closingDay)
        let periodStart = cal.date(byAdding: .day, value: 1, to: prevClosing) ?? prevClosing
        let payAnchor = cal.date(byAdding: .month, value: place.payMonthOffset,
                                 to: periodEnd) ?? periodEnd
        let payday = PaydayCalculator.adjust(
            PaydayCalculator.dayInMonth(of: payAnchor, day: place.payday),
            mode: place.holidayAdjustment)
        return PaydayCalculator.PaydayInfo(periodStart: periodStart,
                                           periodEnd: periodEnd, payday: payday)
    }

    private var selectedPlace: Workplace? {
        workplaces.first { $0.name == workplaceName }
    }

    private func estimateItems(month: Date,
                               workplaceName name: String) -> PayslipAnalyzer.Items {
        var total = PayslipAnalyzer.Items()
        for place in workplaces where name.isEmpty || place.name == name {
            let info = periodInfo(for: place, closingMonth: month)
            let est = PayslipAnalyzer.estimate(
                place: place, shifts: shifts,
                periodStart: info.periodStart, periodEnd: info.periodEnd)
            total.basic += est.basic; total.night += est.night
            total.overtime += est.overtime; total.transport += est.transport
            total.gross += est.gross; total.net += est.net; total.hours += est.hours
            if !name.isEmpty { total.hourlyWage = est.hourlyWage }
        }
        return total
    }

    private var estimateItems: PayslipAnalyzer.Items {
        estimateItems(month: monthDate, workplaceName: workplaceName)
    }

    private var analysis: PayslipAnalyzer.Analysis {
        var slip = items
        if let net = Double(netText.filter { $0.isNumber }) { slip.net = net }
        return PayslipAnalyzer.analyze(slip: slip, estimate: estimateItems)
    }

    @ViewBuilder
    private var analysisSection: some View {
        let result = analysis
        if !result.rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(L.t("Analysis (app vs slip)", "বিশ্লেষণ (app বনাম স্লিপ)"))
                    .font(.subheadline.weight(.semibold))
                AnalysisTableView(rows: result.rows, currencySymbol: currencySymbol)
                ForEach(result.reasons, id: \.self) { reason in
                    Text("• " + reason).font(.caption).foregroundStyle(.secondary)
                }
                if selectedPlace != nil, result.wageFound > 0,
                   abs(result.wageFound - result.wageInApp) >= 1 {
                    Toggle(isOn: $acceptWageUpdate) {
                        Text(L.t("Update wage to \(MoneyFormatter.string(result.wageFound, symbol: currencySymbol))/h from this period",
                                 "এই period থেকে wage \(MoneyFormatter.string(result.wageFound, symbol: currencySymbol))/h করো"))
                            .font(.caption)
                    }
                }
            }
        }
    }

    /// Expected pay for a salary month: each workplace's
    /// closing-day period ending in that month (same rule as
    /// the Salary tab), filtered to the chosen workplace.
    private func expectedAmount(month: Date, workplaceName name: String) -> Double {
        let cal = Calendar.current
        var total = 0.0
        for place in workplaces where name.isEmpty || place.name == name {
            let info = periodInfo(for: place, closingMonth: month)
            var active = false
            for shift in shifts where shift.workplace?.id == place.id {
                let day = cal.startOfDay(for: shift.start)
                if day >= cal.startOfDay(for: info.periodStart),
                   day <= cal.startOfDay(for: info.periodEnd) {
                    total += shift.pay
                    active = true
                }
            }
            if active || place.payType == .monthly {
                if place.payType == .monthly { total += place.monthlyWage }
                total += place.transportPerMonth - place.monthlyDeductionsTotal
            }
        }
        return total
    }

    private var expectedAmount: Double {
        expectedAmount(month: monthDate, workplaceName: workplaceName)
    }

    @MainActor
    private func delete(_ record: PayslipRecord) {
        modelContext.delete(record)
        try? modelContext.save()
        SyncService.shared.syncNow()
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        saveStatus = ""
        Task { await saveAsync() }
    }

    @MainActor
    private func saveAsync() async {
        defer { isSaving = false }
        guard let net = Double(netText.filter { $0.isNumber }) else { return }
        let key = Self.monthKey(year: salaryYear, month: salaryMonth)
        let photoJPEG = draftImage?.jpegData(compressionQuality: 0.8)
        var driveFileID = ""
        var driveFileName = ""
        if storageLocation == "drive" {
            guard let photoJPEG else { return }
            let placePart = workplaceName.isEmpty
                ? "payslip"
                : workplaceName.replacingOccurrences(of: " ", with: "-")
            let fileName = "payslip-\(key)-\(placePart).jpg"
            do {
                let uploaded = try await GoogleDriveService.uploadPayslipPhoto(
                    photoJPEG, fileName: fileName)
                driveFileID = uploaded.id
                driveFileName = uploaded.name
            } catch {
                // No silent fallback: the user picked Drive.
                saveStatus = error.localizedDescription
                return
            }
        }
        let record = PayslipRecord(
            monthKey: key,
            workplaceName: workplaceName,
            photoData: photoJPEG,
            ocrText: ocrText,
            netAmount: net,
            grossAmount: grossAmount,
            expectedAmount: expectedAmount)
        record.basicPay = items.basic
        record.nightPay = items.night
        record.overtimePay = items.overtime
        record.transportPay = items.transport
        record.taxAmount = items.tax
        record.workHours = items.hours
        record.hourlyWageFound = items.hourlyWage
        record.storageLocationRaw = storageLocation
        record.driveFileID = driveFileID
        record.driveFileName = driveFileName
        if let data = try? JSONEncoder().encode(analysis) {
            record.analysisJSON = String(data: data, encoding: .utf8) ?? ""
        }
        modelContext.insert(record)
        // Learn + wage auto-adjust, only for a single workplace.
        if let place = selectedPlace {
            let learned = PayslipAnalyzer.learnedFactor(
                current: place.payslipAdjustmentFactor,
                samples: place.payslipAdjustmentSamples,
                net: net, expected: expectedAmount)
            place.payslipAdjustmentFactor = learned.factor
            place.payslipAdjustmentSamples = learned.samples
            let info = periodInfo(for: place, closingMonth: monthDate)
            if acceptWageUpdate, items.hourlyWage > 0,
               abs(items.hourlyWage - place.hourlyRate(on: info.periodEnd)) >= 1 {
                let rate = WageRate(amount: items.hourlyWage,
                                    effectiveFrom: info.periodStart,
                                    workplace: place)
                modelContext.insert(rate)
            }
        }
        try? modelContext.save()
        SyncService.shared.syncNow()
        saveStatus = storageLocation == "drive"
            ? L.t("Saved — photo is in Google Drive (\(driveFileName)).",
                  "সেভ হয়েছে — ছবি Google Drive-এ (\(driveFileName))।")
            : L.t("Saved — photo syncs through Supabase.",
                  "সেভ হয়েছে — ছবি Supabase দিয়ে sync হবে।")
        items = PayslipAnalyzer.Items()
        acceptWageUpdate = false
        draftImage = nil
        netText = ""
        ocrText = ""
        grossAmount = 0
        pickerItem = nil
    }

    /// Applies an edit: recomputes expected amount + analysis for
    /// the (possibly changed) month/workplace, uploads to Drive
    /// first when the storage choice switches to Drive.
    @MainActor
    private func applyEdit(_ edit: PayslipEditView.Edit,
                           to record: PayslipRecord) async throws {
        var driveFileID = record.driveFileID
        var driveFileName = record.driveFileName
        if edit.storageLocation == "drive", driveFileID.isEmpty {
            guard let photo = record.photoData else {
                throw GoogleDriveService.DriveError.http(
                    0, L.t("No photo on this phone to upload.",
                           "এই phone-এ upload করার মতো ছবি নাই।"))
            }
            let key = Self.monthKey(year: edit.year, month: edit.month)
            let placePart = edit.workplaceName.isEmpty
                ? "payslip"
                : edit.workplaceName.replacingOccurrences(of: " ", with: "-")
            let uploaded = try await GoogleDriveService.uploadPayslipPhoto(
                photo, fileName: "payslip-\(key)-\(placePart).jpg")
            driveFileID = uploaded.id
            driveFileName = uploaded.name
        }
        let month = Calendar.current.date(
            from: DateComponents(year: edit.year, month: edit.month, day: 1))
            ?? monthDate
        var slip = PayslipAnalyzer.Items()
        slip.basic = edit.basic; slip.night = edit.night
        slip.overtime = edit.overtime; slip.transport = edit.transport
        slip.gross = edit.gross; slip.tax = edit.tax
        slip.net = edit.net; slip.hours = edit.hours
        slip.hourlyWage = record.hourlyWageFound
        let result = PayslipAnalyzer.analyze(
            slip: slip,
            estimate: estimateItems(month: month, workplaceName: edit.workplaceName))

        record.monthKey = Self.monthKey(year: edit.year, month: edit.month)
        record.workplaceName = edit.workplaceName
        record.netAmount = edit.net
        record.grossAmount = edit.gross
        record.basicPay = edit.basic
        record.nightPay = edit.night
        record.overtimePay = edit.overtime
        record.transportPay = edit.transport
        record.taxAmount = edit.tax
        record.workHours = edit.hours
        record.expectedAmount = expectedAmount(month: month,
                                               workplaceName: edit.workplaceName)
        record.storageLocationRaw = edit.storageLocation
        record.driveFileID = driveFileID
        record.driveFileName = driveFileName
        if let data = try? JSONEncoder().encode(result) {
            record.analysisJSON = String(data: data, encoding: .utf8) ?? ""
        }
        try? modelContext.save()
        SyncService.shared.syncNow()
    }

    @MainActor
    private func read(_ image: UIImage) async {
        draftImage = image
        isReading = true
        saveStatus = ""
        let text = await Self.recognizeText(in: image)
        ocrText = text
        items = PayslipAnalyzer.extract(from: text)
        if items.net > 0 { netText = String(Int(items.net)) }
        grossAmount = items.gross
        acceptWageUpdate = false
        isReading = false
    }

    /// Vision OCR, Japanese + English. Runs off the main actor.
    private static func recognizeText(in image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }
        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            var resumed = false
            func resumeOnce(_ value: String) {
                lock.lock(); defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }
            let request = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation] ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                resumeOnce(lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["ja-JP", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do { try handler.perform([request]) }
                catch { resumeOnce("") }
            }
        }
    }

    /// Net = amount on/near a 差引支給額・手取り・振込 line;
    /// gross = amount near 総支給額. Fallback: largest amount = net.
    static func extractAmounts(from text: String) -> (net: Double?, gross: Double?) {
        func amounts(in line: String) -> [Double] {
            let cleaned = line.replacingOccurrences(of: ",", with: "")
            var result: [Double] = []
            var current = ""
            for ch in cleaned {
                if ch.isNumber { current.append(ch) }
                else {
                    if current.count >= 4, let v = Double(current) { result.append(v) }
                    current = ""
                }
            }
            if current.count >= 4, let v = Double(current) { result.append(v) }
            return result.filter { $0 >= 1000 && $0 <= 2_000_000 }
        }
        let lines = text.components(separatedBy: "\n")
        var net: Double?
        var gross: Double?
        for (i, line) in lines.enumerated() {
            let nearby = (line + " " + (lines[safe: i + 1] ?? ""))
            if net == nil,
               line.contains("差引") || line.contains("手取") || line.contains("振込") {
                net = amounts(in: nearby).max()
            }
            if gross == nil, line.contains("総支給") {
                gross = amounts(in: nearby).max()
            }
        }
        if net == nil {
            net = lines.flatMap { amounts(in: $0) }.max()
        }
        return (net, gross)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// Month + year pickers (no day — a payslip belongs to a
/// salary month, the closing period ending in that month).
struct MonthYearPicker: View {
    @Binding var month: Int
    @Binding var year: Int

    var body: some View {
        let currentYear = Calendar.current.component(.year, from: Date())
        let years = Array(min(currentYear - 5, year)...max(currentYear + 1, year))
        HStack {
            Text(L.t("Salary month", "বেতনের মাস"))
            Spacer()
            Picker(L.t("Month", "মাস"), selection: $month) {
                ForEach(1...12, id: \.self) { value in
                    Text(Calendar.current.monthSymbols[value - 1]).tag(value)
                }
            }
            .labelsHidden()
            Picker(L.t("Year", "বছর"), selection: $year) {
                ForEach(years, id: \.self) { value in
                    Text(String(value)).tag(value)
                }
            }
            .labelsHidden()
        }
    }
}

/// Clean comparison table: item | App | Payslip | difference.
/// Large differences get a tinted row so they stand out.
struct AnalysisTableView: View {
    let rows: [PayslipAnalyzer.Row]
    let currencySymbol: String

    var body: some View {
        VStack(spacing: 0) {
            headerRow
            Divider()
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    Text(row.label)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(value(row.estimate, hours: row.isHours))
                        .font(.caption).monospacedDigit()
                        .frame(width: 84, alignment: .trailing)
                    Text(value(row.slip, hours: row.isHours))
                        .font(.caption).monospacedDigit()
                        .frame(width: 84, alignment: .trailing)
                    Text(diffValue(row))
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(diffColor(row))
                        .frame(width: 76, alignment: .trailing)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                .background(isLarge(row)
                            ? Color.red.opacity(0.08) : Color.clear)
                if row.id != rows.last?.id { Divider() }
            }
        }
        .background(Color.white.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(L.t("Item", "আইটেম"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(L.t("App", "App")).frame(width: 84, alignment: .trailing)
            Text(L.t("Payslip", "স্লিপ")).frame(width: 84, alignment: .trailing)
            Text(L.t("Diff", "পার্থক্য")).frame(width: 76, alignment: .trailing)
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.secondary)
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
    }

    private func value(_ amount: Double, hours: Bool) -> String {
        hours ? String(format: "%.1fh", amount)
              : MoneyFormatter.string(amount, symbol: currencySymbol)
    }

    private func diffValue(_ row: PayslipAnalyzer.Row) -> String {
        row.isHours
            ? String(format: "%+.1fh", row.diff)
            : (row.diff >= 0 ? "+" : "")
                + MoneyFormatter.string(row.diff, symbol: currencySymbol)
    }

    private func isLarge(_ row: PayslipAnalyzer.Row) -> Bool {
        if row.isHours { return abs(row.diff) >= 1 }
        return abs(row.diff) >= max(500, row.estimate * 0.05)
    }

    private func diffColor(_ row: PayslipAnalyzer.Row) -> Color {
        if abs(row.diff) < 1 { return .secondary }
        return row.diff > 0 ? .green : .red
    }
}

/// Saved payslip detail: photo (downloaded from Drive when only
/// metadata synced), amounts, analysis table, edit/delete.
struct PayslipDetailView: View {
    let record: PayslipRecord
    let currencySymbol: String
    var onEdit: () -> Void
    var onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var downloadedImage: UIImage?
    @State private var isDownloading = false
    @State private var downloadStatus = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let image = photoImage {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    } else if record.isDriveStored, !record.driveFileID.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L.t("Photo is in Google Drive (\(record.driveFileName)).",
                                     "ছবি Google Drive-এ আছে (\(record.driveFileName))।"))
                                .font(.caption).foregroundStyle(.secondary)
                            Button {
                                downloadPhoto()
                            } label: {
                                if isDownloading {
                                    HStack { ProgressView()
                                        Text(L.t("Downloading…", "Download হচ্ছে…")) }
                                } else {
                                    Label(L.t("Download photo from Drive",
                                              "Drive থেকে ছবি download করো"),
                                          systemImage: "arrow.down.circle")
                                }
                            }
                            .disabled(isDownloading)
                            if !downloadStatus.isEmpty {
                                Text(downloadStatus)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("\(PayslipView.monthTitle(record.monthKey))"
                         + (record.workplaceName.isEmpty
                            ? "" : " · \(record.workplaceName)"))
                        .font(.headline)
                    Label(record.isDriveStored
                          ? L.t("Saved in Google Drive", "Google Drive-এ সেভ")
                          : L.t("Saved in Supabase", "Supabase-এ সেভ"),
                          systemImage: record.isDriveStored
                              ? "externaldrive" : "cloud")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(L.t("Net \(MoneyFormatter.string(record.netAmount, symbol: currencySymbol)) · Expected \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol)) · Diff \(record.difference >= 0 ? "+" : "")\(MoneyFormatter.string(record.difference, symbol: currencySymbol))",
                             "হাতে \(MoneyFormatter.string(record.netAmount, symbol: currencySymbol)) · হিসাব \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol)) · পার্থক্য \(record.difference >= 0 ? "+" : "")\(MoneyFormatter.string(record.difference, symbol: currencySymbol))"))
                        .font(.subheadline)
                    if let saved = savedAnalysis, !saved.rows.isEmpty {
                        Text(L.t("Analysis (app vs slip)", "বিশ্লেষণ (app বনাম স্লিপ)"))
                            .font(.subheadline.weight(.semibold))
                        AnalysisTableView(rows: saved.rows,
                                          currencySymbol: currencySymbol)
                        ForEach(saved.reasons, id: \.self) { reason in
                            Text("• " + reason)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !record.ocrText.isEmpty {
                        Text(record.ocrText)
                            .font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(16)
            }
            .refPage()
            .navigationTitle(L.t("Payslip", "পে-স্লিপ"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { onEdit() } label: {
                            Label(L.t("Edit", "এডিট করো"), systemImage: "pencil")
                        }
                        Button(role: .destructive) { onDelete() } label: {
                            Label(L.t("Delete", "মুছে ফেলো"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("Close", "বন্ধ করো")) { dismiss() }
                }
            }
        }
    }

    private var photoImage: UIImage? {
        if let downloadedImage { return downloadedImage }
        guard let data = record.photoData else { return nil }
        return UIImage(data: data)
    }

    private var savedAnalysis: PayslipAnalyzer.Analysis? {
        guard let data = record.analysisJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PayslipAnalyzer.Analysis.self, from: data)
    }

    private func downloadPhoto() {
        isDownloading = true
        downloadStatus = ""
        Task {
            do {
                let data = try await GoogleDriveService.downloadPhoto(
                    fileID: record.driveFileID)
                await MainActor.run {
                    downloadedImage = UIImage(data: data)
                    // Keep it on this phone too, so it shows offline.
                    record.photoData = data
                    try? modelContext.save()
                    isDownloading = false
                }
            } catch {
                await MainActor.run {
                    downloadStatus = error.localizedDescription
                    isDownloading = false
                }
            }
        }
    }
}

/// Edit a saved payslip with plain values only (never a draft
/// SwiftData model). Save recomputes expected + analysis.
struct PayslipEditView: View {
    struct Edit {
        var month: Int
        var year: Int
        var workplaceName: String
        var net: Double
        var gross: Double
        var basic: Double
        var night: Double
        var overtime: Double
        var transport: Double
        var tax: Double
        var hours: Double
        var storageLocation: String
    }

    let workplaceNames: [String]
    var onSave: (Edit) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var month: Int
    @State private var year: Int
    @State private var workplaceName: String
    @State private var netText: String
    @State private var grossText: String
    @State private var basicText: String
    @State private var nightText: String
    @State private var overtimeText: String
    @State private var transportText: String
    @State private var taxText: String
    @State private var hoursText: String
    @State private var storageLocation: String
    @State private var isSaving = false
    @State private var errorText = ""

    init(record: PayslipRecord, workplaceNames: [String],
         onSave: @escaping (Edit) async throws -> Void) {
        self.workplaceNames = workplaceNames
        self.onSave = onSave
        let parts = record.monthKey.split(separator: "-")
        _month = State(initialValue: parts.count == 2 ? Int(parts[1]) ?? 1 : 1)
        _year = State(initialValue: parts.count == 2
                      ? Int(parts[0]) ?? Calendar.current.component(.year, from: Date())
                      : Calendar.current.component(.year, from: Date()))
        _workplaceName = State(initialValue: record.workplaceName)
        _netText = State(initialValue: Self.text(record.netAmount))
        _grossText = State(initialValue: Self.text(record.grossAmount))
        _basicText = State(initialValue: Self.text(record.basicPay))
        _nightText = State(initialValue: Self.text(record.nightPay))
        _overtimeText = State(initialValue: Self.text(record.overtimePay))
        _transportText = State(initialValue: Self.text(record.transportPay))
        _taxText = State(initialValue: Self.text(record.taxAmount))
        _hoursText = State(initialValue: record.workHours > 0
                           ? String(format: "%.1f", record.workHours) : "")
        _storageLocation = State(initialValue: record.storageLocationRaw)
    }

    private static func text(_ value: Double) -> String {
        value > 0 ? String(Int(value.rounded())) : ""
    }

    private func amount(_ text: String) -> Double {
        Double(text.filter { $0.isNumber || $0 == "." }) ?? 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L.t("Payslip", "পে-স্লিপ")) {
                    MonthYearPicker(month: $month, year: $year)
                    Picker(L.t("Workplace", "কাজের জায়গা"), selection: $workplaceName) {
                        Text(L.t("All workplaces", "সব কাজের জায়গা")).tag("")
                        ForEach(workplaceNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                        // Keep a renamed/removed workplace selectable.
                        if !workplaceName.isEmpty,
                           !workplaceNames.contains(workplaceName) {
                            Text(workplaceName).tag(workplaceName)
                        }
                    }
                }
                Section(L.t("Amounts", "টাকার হিসাব")) {
                    amountRow(L.t("Net pay (手取り)", "হাতে পাওয়া (手取り)"), $netText)
                    amountRow(L.t("Gross (総支給額)", "মোট (総支給額)"), $grossText)
                    amountRow(L.t("Basic (基本給)", "বেসিক (基本給)"), $basicText)
                    amountRow(L.t("Night (深夜手当)", "রাতের (深夜手当)"), $nightText)
                    amountRow(L.t("Overtime (残業手当)", "ওভারটাইম (残業手当)"), $overtimeText)
                    amountRow(L.t("Transport (交通費)", "যাতায়াত (交通費)"), $transportText)
                    amountRow(L.t("Tax (所得税)", "ট্যাক্স (所得税)"), $taxText)
                    amountRow(L.t("Hours (労働時間)", "ঘণ্টা (労働時間)"), $hoursText,
                              decimal: true)
                }
                Section(L.t("Save photo to", "ছবি কোথায় সেভ হবে")) {
                    Picker(L.t("Save photo to", "ছবি কোথায় সেভ হবে"),
                           selection: $storageLocation) {
                        Text("Supabase").tag("supabase")
                        Text("Google Drive").tag("drive")
                    }
                    .pickerStyle(.segmented)
                    Text(L.t("Switching to Google Drive uploads the photo on save. Switching back keeps the Drive copy.",
                             "Google Drive বেছে নিলে save-এর সময় ছবি upload হবে। ফিরে আসলে Drive-এর copy থেকেই যাবে।"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !errorText.isEmpty {
                    Text(errorText).font(.caption).foregroundStyle(.red)
                }
            }
            .refPage()
            .navigationTitle(L.t("Edit payslip", "পে-স্লিপ এডিট"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("Cancel", "বাতিল")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? L.t("Saving…", "সেভ হচ্ছে…")
                                    : L.t("Save", "সেভ করো")) {
                        saveEdit()
                    }
                    .disabled(isSaving || amount(netText) <= 0)
                }
            }
        }
    }

    private func amountRow(_ title: String, _ text: Binding<String>,
                           decimal: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: text)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 130)
        }
    }

    private func saveEdit() {
        isSaving = true
        errorText = ""
        let edit = Edit(month: month, year: year,
                        workplaceName: workplaceName,
                        net: amount(netText), gross: amount(grossText),
                        basic: amount(basicText), night: amount(nightText),
                        overtime: amount(overtimeText),
                        transport: amount(transportText), tax: amount(taxText),
                        hours: amount(hoursText),
                        storageLocation: storageLocation)
        Task {
            do {
                try await onSave(edit)
                await MainActor.run { isSaving = false; dismiss() }
            } catch {
                await MainActor.run {
                    isSaving = false
                    errorText = error.localizedDescription
                }
            }
        }
    }
}

/// Minimal camera wrapper for payslip photos.
private struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate,
                             UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImage(image)
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
