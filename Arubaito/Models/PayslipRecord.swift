import Foundation
import SwiftData

/// A saved payslip (給与明細) photo + OCR check result, kept monthly.
/// Photo stored externally by SwiftData so the main store stays light.
@Model
final class PayslipRecord {
    @Attribute(.unique) var id: UUID
    /// "yyyy-MM" salary month this payslip belongs to.
    var monthKey: String
    var workplaceName: String
    @Attribute(.externalStorage) var photoData: Data?
    var ocrText: String
    /// Net pay (差引支給額 / 手取り) as confirmed by the user.
    var netAmount: Double
    /// Gross pay (総支給額) if found, else 0.
    var grossAmount: Double
    /// What the app expected for that salary month when saved.
    var expectedAmount: Double
    var createdAt: Date
    // OCR item breakdown (additive, defaulted for migration safety).
    var basicPay: Double = 0
    var nightPay: Double = 0
    var overtimePay: Double = 0
    var transportPay: Double = 0
    var taxAmount: Double = 0
    var workHours: Double = 0
    var hourlyWageFound: Double = 0
    /// JSON of the per-item analysis shown when saved.
    var analysisJSON: String = ""
    /// Where the payslip photo is kept in the cloud:
    /// "supabase" (compressed photo syncs in app_data) or
    /// "drive" (photo uploaded to the user's Google Drive;
    /// only metadata syncs through Supabase).
    var storageLocationRaw: String = "supabase"
    /// Google Drive file id/name when storageLocationRaw == "drive".
    var driveFileID: String = ""
    var driveFileName: String = ""

    init(monthKey: String, workplaceName: String, photoData: Data?,
         ocrText: String, netAmount: Double, grossAmount: Double,
         expectedAmount: Double) {
        self.id = UUID()
        self.monthKey = monthKey
        self.workplaceName = workplaceName
        self.photoData = photoData
        self.ocrText = ocrText
        self.netAmount = netAmount
        self.grossAmount = grossAmount
        self.expectedAmount = expectedAmount
        self.createdAt = Date()
    }

    var difference: Double { netAmount - expectedAmount }

    var isDriveStored: Bool { storageLocationRaw == "drive" }
}
