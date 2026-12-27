import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import Vision

/// Payslip checker: photo -> OCR (Vision, Japanese+English) ->
/// confirm net amount -> compare with the app's expected salary
/// for that month -> save monthly with the photo.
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
    @State private var monthDate = Calendar.current.startOfMonth(for: Date())
    @State private var workplaceName = ""
    @State private var isReading = false
    @State private var viewing: PayslipRecord?

    var body: some View {
        Form {
            Section(L.t("Check a payslip", "পে-স্লিপ চেক করো")) {
                DatePicker(L.t("Salary month", "বেতনের মাস"),
                           selection: $monthDate,
                           displayedComponents: [.date])
                if !workplaces.isEmpty {
                    Picker(L.t("Workplace", "কাজের জায়গা"), selection: $workplaceName) {
                        Text(L.t("All workplaces", "সব কাজের জায়গা")).tag("")
                        ForEach(workplaces) { place in
                            Text(place.name).tag(place.name)
                        }
                    }
                }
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
                    Button {
                        save()
                    } label: {
                        Label(L.t("Save payslip", "পে-স্লিপ সেভ করো"),
                              systemImage: "tray.and.arrow.down")
                    }
                    .disabled(Double(netText.filter { $0.isNumber }) == nil)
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
                                Text(record.monthKey).font(.subheadline.weight(.semibold))
                                if !record.workplaceName.isEmpty {
                                    Text(record.workplaceName)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(MoneyFormatter.string(record.netAmount,
                                                           symbol: currencySymbol))
                                    .font(.subheadline.weight(.bold))
                            }
                            Text(L.t("Expected \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol)) · diff \(record.difference >= 0 ? "+" : "")\(MoneyFormatter.string(record.difference, symbol: currencySymbol))",
                                     "হিসাব \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol)) · পার্থক্য \(record.difference >= 0 ? "+" : "")\(MoneyFormatter.string(record.difference, symbol: currencySymbol))"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    for index in offsets { modelContext.delete(records[index]) }
                    try? modelContext.save()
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
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let data = record.photoData,
                           let image = UIImage(data: data) {
                            Image(uiImage: image)
                                .resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        Text("\(record.monthKey) · \(record.workplaceName)")
                            .font(.headline)
                        Text(L.t("Net \(MoneyFormatter.string(record.netAmount, symbol: currencySymbol)) · Expected \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol))",
                                 "হাতে \(MoneyFormatter.string(record.netAmount, symbol: currencySymbol)) · হিসাব \(MoneyFormatter.string(record.expectedAmount, symbol: currencySymbol))"))
                        if !record.ocrText.isEmpty {
                            Text(record.ocrText)
                                .font(.caption).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(16)
                }
                .navigationTitle(L.t("Payslip", "পে-স্লিপ"))
            }
        }
    }

    /// Expected pay for the chosen salary month. Uses each
    /// workplace's closing-day period ending in that month
    /// (same rule as the Salary tab), filtered to the chosen
    /// workplace when one is picked.
    private var expectedAmount: Double {
        let cal = Calendar.current
        var total = 0.0
        for place in workplaces
        where workplaceName.isEmpty || place.name == workplaceName {
            let periodEnd = PaydayCalculator.closingDate(
                inMonthOf: monthDate, closingDay: place.closingDay)
            let prevAnchor = cal.date(byAdding: .month, value: -1, to: periodEnd) ?? periodEnd
            let prevClosing = PaydayCalculator.closingDate(
                inMonthOf: prevAnchor, closingDay: place.closingDay)
            let periodStart = cal.date(byAdding: .day, value: 1, to: prevClosing) ?? prevClosing
            var active = false
            for shift in shifts where shift.workplace?.id == place.id {
                let day = cal.startOfDay(for: shift.start)
                if day >= cal.startOfDay(for: periodStart),
                   day <= cal.startOfDay(for: periodEnd) {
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

    private func save() {
        guard let net = Double(netText.filter { $0.isNumber }) else { return }
        let c = Calendar.current.dateComponents([.year, .month], from: monthDate)
        let key = String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
        let record = PayslipRecord(
            monthKey: key,
            workplaceName: workplaceName,
            photoData: draftImage?.jpegData(compressionQuality: 0.8),
            ocrText: ocrText,
            netAmount: net,
            grossAmount: grossAmount,
            expectedAmount: expectedAmount)
        modelContext.insert(record)
        try? modelContext.save()
        draftImage = nil
        netText = ""
        ocrText = ""
        grossAmount = 0
        pickerItem = nil
    }

    @MainActor
    private func read(_ image: UIImage) async {
        draftImage = image
        isReading = true
        let text = await Self.recognizeText(in: image)
        ocrText = text
        let amounts = Self.extractAmounts(from: text)
        if let net = amounts.net { netText = String(Int(net)) }
        grossAmount = amounts.gross ?? 0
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
