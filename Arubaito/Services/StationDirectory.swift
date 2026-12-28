import Foundation

/// Bundled station directory (Yokohama/Kanagawa + central Tokyo)
/// for autocomplete. Yahoo Transit has no reliable public suggest
/// endpoint, so suggestions are local; selecting one stores the
/// Japanese name, which Yahoo always resolves correctly.
enum StationDirectory {
    struct Station: Identifiable, Equatable {
        var english: String
        var japanese: String
        var lines: String
        var id: String { japanese }
        var title: String { "\(english) (\(japanese))" }
    }

    static let all: [Station] = [
        .init(english: "Yokohama", japanese: "横浜", lines: "Keikyu/Sotetsu/JR / Yokohama Subway Blue"),
        .init(english: "Hinodecho", japanese: "日ノ出町", lines: "Keikyu"),
        .init(english: "Koganecho", japanese: "黄金町", lines: "Keikyu"),
        .init(english: "Minami-Ota", japanese: "南太田", lines: "Keikyu"),
        .init(english: "Idogaya", japanese: "井土ヶ谷", lines: "Keikyu"),
        .init(english: "Gumyoji", japanese: "弘明寺", lines: "Keikyu"),
        .init(english: "Kami-Ooka", japanese: "上大岡", lines: "Keikyu / Yokohama Subway Blue"),
        .init(english: "Sakuragicho", japanese: "桜木町", lines: "JR Negishi / Yokohama Subway Blue"),
        .init(english: "Kannai", japanese: "関内", lines: "JR Negishi / Yokohama Subway Blue"),
        .init(english: "Ishikawacho", japanese: "石川町", lines: "JR Negishi"),
        .init(english: "Yamate", japanese: "山手", lines: "JR Negishi"),
        .init(english: "Negishi", japanese: "根岸", lines: "JR Negishi"),
        .init(english: "Isogo", japanese: "磯子", lines: "JR Negishi"),
        .init(english: "Shin-Sugita", japanese: "新杉田", lines: "JR Negishi"),
        .init(english: "Higashi-Kanagawa", japanese: "東神奈川", lines: "JR Keihin-Tohoku"),
        .init(english: "Shin-Koyasu", japanese: "新子安", lines: "JR Keihin-Tohoku"),
        .init(english: "Tsurumi", japanese: "鶴見", lines: "JR Keihin-Tohoku"),
        .init(english: "Kawasaki", japanese: "川崎", lines: "JR Keihin-Tohoku"),
        .init(english: "Kamata", japanese: "蒲田", lines: "JR Keihin-Tohoku"),
        .init(english: "Omori", japanese: "大森", lines: "JR Keihin-Tohoku"),
        .init(english: "Shinagawa", japanese: "品川", lines: "JR"),
        .init(english: "Shimbashi", japanese: "新橋", lines: "JR"),
        .init(english: "Tokyo", japanese: "東京", lines: "JR"),
        .init(english: "Kanda", japanese: "神田", lines: "JR"),
        .init(english: "Akihabara", japanese: "秋葉原", lines: "JR"),
        .init(english: "Ueno", japanese: "上野", lines: "JR"),
        .init(english: "Ikebukuro", japanese: "池袋", lines: "JR"),
        .init(english: "Shinjuku", japanese: "新宿", lines: "JR"),
        .init(english: "Shibuya", japanese: "渋谷", lines: "JR / Tokyu Toyoko"),
        .init(english: "Harajuku", japanese: "原宿", lines: "JR"),
        .init(english: "Ebisu", japanese: "恵比寿", lines: "JR"),
        .init(english: "Meguro", japanese: "目黒", lines: "JR"),
        .init(english: "Gotanda", japanese: "五反田", lines: "JR"),
        .init(english: "Osaki", japanese: "大崎", lines: "JR"),
        .init(english: "Tamachi", japanese: "田町", lines: "JR"),
        .init(english: "Wadamachi", japanese: "和田町", lines: "Sotetsu"),
        .init(english: "Hoshikawa", japanese: "星川", lines: "Sotetsu"),
        .init(english: "Tennocho", japanese: "天王町", lines: "Sotetsu"),
        .init(english: "Nishi-Yokohama", japanese: "西横浜", lines: "Sotetsu"),
        .init(english: "Hiranumabashi", japanese: "平沼橋", lines: "Sotetsu"),
        .init(english: "Kamihoshikawa", japanese: "上星川", lines: "Sotetsu"),
        .init(english: "Nishiya", japanese: "西谷", lines: "Sotetsu"),
        .init(english: "Tsurugamine", japanese: "鶴ヶ峰", lines: "Sotetsu"),
        .init(english: "Futamatagawa", japanese: "二俣川", lines: "Sotetsu"),
        .init(english: "Yamato", japanese: "大和", lines: "Sotetsu"),
        .init(english: "Ebina", japanese: "海老名", lines: "Sotetsu"),
        .init(english: "Shonandai", japanese: "湘南台", lines: "Sotetsu / Yokohama Subway Blue"),
        .init(english: "Izumino", japanese: "いずみ野", lines: "Sotetsu"),
        .init(english: "Hazawa-Yokohama-Kokudai", japanese: "羽沢横浜国大", lines: "Sotetsu"),
        .init(english: "Shin-Yokohama", japanese: "新横浜", lines: "Sotetsu/JR / Yokohama Subway Blue"),
        .init(english: "Musashi-Kosugi", japanese: "武蔵小杉", lines: "JR Yokosuka / Tokyu Toyoko"),
        .init(english: "Nishi-Oi", japanese: "西大井", lines: "JR Yokosuka"),
        .init(english: "Higashi-Totsuka", japanese: "東戸塚", lines: "JR Yokosuka"),
        .init(english: "Totsuka", japanese: "戸塚", lines: "JR Yokosuka / Yokohama Subway Blue"),
        .init(english: "Ofuna", japanese: "大船", lines: "JR Yokosuka"),
        .init(english: "Kamakura", japanese: "鎌倉", lines: "JR Yokosuka"),
        .init(english: "Zushi", japanese: "逗子", lines: "JR Yokosuka"),
        .init(english: "Yokosuka", japanese: "横須賀", lines: "JR Yokosuka"),
        .init(english: "Keikyu Kamata", japanese: "京急蒲田", lines: "Keikyu"),
        .init(english: "Haneda Airport Terminal 1·2", japanese: "羽田空港第1・第2ターミナル", lines: "Keikyu"),
        .init(english: "Keikyu Kawasaki", japanese: "京急川崎", lines: "Keikyu"),
        .init(english: "Keikyu Tsurumi", japanese: "京急鶴見", lines: "Keikyu"),
        .init(english: "Namamugi", japanese: "生麦", lines: "Keikyu"),
        .init(english: "Keikyu Higashi-Kanagawa", japanese: "京急東神奈川", lines: "Keikyu"),
        .init(english: "Kanagawa", japanese: "神奈川", lines: "Keikyu"),
        .init(english: "Tobe", japanese: "戸部", lines: "Keikyu"),
        .init(english: "Yokosuka-Chuo", japanese: "横須賀中央", lines: "Keikyu"),
        .init(english: "Kanazawa-Bunko", japanese: "金沢文庫", lines: "Keikyu"),
        .init(english: "Keikyu Kurihama", japanese: "京急久里浜", lines: "Keikyu"),
        .init(english: "Miurakaigan", japanese: "三浦海岸", lines: "Keikyu"),
        .init(english: "Zushi-Hayama", japanese: "逗子・葉山", lines: "Keikyu"),
        .init(english: "Kikuna", japanese: "菊名", lines: "Tokyu Toyoko"),
        .init(english: "Hiyoshi", japanese: "日吉", lines: "Tokyu Toyoko / Yokohama Subway Green"),
        .init(english: "Jiyugaoka", japanese: "自由が丘", lines: "Tokyu Toyoko"),
        .init(english: "Naka-Meguro", japanese: "中目黒", lines: "Tokyu Toyoko"),
        .init(english: "Daikanyama", japanese: "代官山", lines: "Tokyu Toyoko"),
        .init(english: "Motomachi-Chukagai", japanese: "元町・中華街", lines: "Minatomirai"),
        .init(english: "Nihon-Odori", japanese: "日本大通り", lines: "Minatomirai"),
        .init(english: "Bashamichi", japanese: "馬車道", lines: "Minatomirai"),
        .init(english: "Minatomirai", japanese: "みなとみらい", lines: "Minatomirai"),
        .init(english: "Shin-Takashima", japanese: "新高島", lines: "Minatomirai"),
        .init(english: "Azamino", japanese: "あざみ野", lines: "Tokyu Den-en-toshi"),
        .init(english: "Aobadai", japanese: "青葉台", lines: "Tokyu Den-en-toshi"),
        .init(english: "Nagatsuta", japanese: "長津田", lines: "Tokyu Den-en-toshi"),
        .init(english: "Chuo-Rinkan", japanese: "中央林間", lines: "Tokyu Den-en-toshi"),
        .init(english: "Futako-Tamagawa", japanese: "二子玉川", lines: "Tokyu Den-en-toshi"),
        .init(english: "Sangenjaya", japanese: "三軒茶屋", lines: "Tokyu Den-en-toshi"),
        .init(english: "Machida", japanese: "町田", lines: "JR Yokohama/Odakyu"),
        .init(english: "Sagami-Ono", japanese: "相模大野", lines: "Odakyu"),
        .init(english: "Hon-Atsugi", japanese: "本厚木", lines: "Odakyu"),
        .init(english: "Odawara", japanese: "小田原", lines: "Odakyu/JR"),
        .init(english: "Hakone-Yumoto", japanese: "箱根湯本", lines: "Odakyu"),
        .init(english: "Katase-Enoshima", japanese: "片瀬江ノ島", lines: "Odakyu"),
        .init(english: "Fujisawa", japanese: "藤沢", lines: "JR Tokaido"),
        .init(english: "Hiratsuka", japanese: "平塚", lines: "JR Tokaido"),
        .init(english: "Chigasaki", japanese: "茅ヶ崎", lines: "JR Tokaido"),
        .init(english: "Atsugi", japanese: "厚木", lines: "JR Sagami"),
        .init(english: "Hashimoto", japanese: "橋本", lines: "JR Yokohama"),
        .init(english: "Hachioji", japanese: "八王子", lines: "JR Yokohama"),
        .init(english: "Center-Minami", japanese: "センター南", lines: "Yokohama Subway Blue / Yokohama Subway Green"),
        .init(english: "Center-Kita", japanese: "センター北", lines: "Yokohama Subway Blue"),
        .init(english: "Kita-Shin-Yokohama", japanese: "北新横浜", lines: "Yokohama Subway Blue"),
        .init(english: "Mitsuzawa-Kamicho", japanese: "三ツ沢上町", lines: "Yokohama Subway Blue"),
        .init(english: "Isezaki-Chojamachi", japanese: "伊勢佐木長者町", lines: "Yokohama Subway Blue"),
        .init(english: "Bandobashi", japanese: "阪東橋", lines: "Yokohama Subway Blue"),
        .init(english: "Yoshinocho", japanese: "吉野町", lines: "Yokohama Subway Blue"),
        .init(english: "Shimonagaya", japanese: "下永谷", lines: "Yokohama Subway Blue"),
        .init(english: "Nakayama", japanese: "中山", lines: "Yokohama Subway Green"),
        .init(english: "Kawawacho", japanese: "川和町", lines: "Yokohama Subway Green"),
    ]

    static func suggestions(for query: String) -> [Station] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 1 else { return [] }
        let folded = (q.applyingTransform(.stripDiacritics, reverse: false) ?? q).lowercased()
        return all.filter {
            $0.japanese.contains(q)
                || $0.english.lowercased().contains(folded)
        }.prefix(8).map { $0 }
    }

    /// Japanese name for a stored English/Japanese station, if known.
    static func japaneseName(for name: String) -> String? {
        let folded = (name.applyingTransform(.stripDiacritics, reverse: false) ?? name)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.first {
            $0.japanese == name || $0.english.lowercased() == folded
        }?.japanese
    }
}
