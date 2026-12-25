import Foundation
import SwiftData
import SwiftUI

@Model
final class Workplace {
    @Attribute(.unique) var id: UUID
    var name: String
    var hourlyWage: Double
    var colorHex: String
    var nightPremiumEnabled: Bool
    var createdAt: Date

    @Relationship(deleteRule: .nullify, inverse: \Shift.workplace)
    var shifts: [Shift] = []

    init(name: String, hourlyWage: Double, colorHex: String, nightPremiumEnabled: Bool = true) {
        self.id = UUID()
        self.name = name
        self.hourlyWage = hourlyWage
        self.colorHex = colorHex
        self.nightPremiumEnabled = nightPremiumEnabled
        self.createdAt = Date()
    }

    var color: Color { Color(hex: colorHex) }

    /// Palette offered in the workplace editor.
    static let palette: [String] = [
        "#FF6B6B", "#FF9F43", "#FECA57", "#1DD1A1", "#10AC84",
        "#48DBFB", "#2E86DE", "#5F27CD", "#FF9FF3", "#F368E0",
        "#8395A7", "#222F3E"
    ]
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    var hexString: String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X",
                      Int((r * 255).rounded()),
                      Int((g * 255).rounded()),
                      Int((b * 255).rounded()))
    }
}
