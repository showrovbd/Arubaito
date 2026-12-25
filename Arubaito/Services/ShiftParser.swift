import Foundation

// MARK: - Parsed result (pure values, never a SwiftData model)

/// One thing the parser was unsure about. The confirm card shows these
/// so a voice mis-hearing is caught before anything is inserted.
enum ParseIssue: Equatable {
    case noDate            // no day mentioned — assumed `defaultDay`/today
    case noTime            // no time mentioned — assumed 17:00–22:00
    case onlyStartTime     // one time only — assumed a 5h shift
    case ambiguousAmPm     // "5-10" with no সকাল/বিকাল/am/pm — guessed
    case overnight         // ends after midnight, next calendar day
    case workplaceNotHeard // nothing left over that could be a workplace
    case extraTimesIgnored // more than two times mentioned

    var message: String {
        switch self {
        case .noDate:
            return L.t("No date heard — check the date.",
                       "তারিখ শুনতে পাইনি — তারিখটা দেখে নাও।")
        case .noTime:
            return L.t("No time heard — check the times.",
                       "সময় শুনতে পাইনি — সময়টা দেখে নাও।")
        case .onlyStartTime:
            return L.t("Only a start time heard — end assumed +5h.",
                       "শুধু শুরুর সময় শুনেছি — শেষ +৫ ঘণ্টা ধরা হয়েছে।")
        case .ambiguousAmPm:
            return L.t("AM/PM was guessed — check the times.",
                       "সকাল/বিকাল আন্দাজ করা হয়েছে — সময়টা দেখে নাও।")
        case .overnight:
            return L.t("Overnight — ends the next day.",
                       "রাতের শিফট — পরের দিন শেষ হবে।")
        case .workplaceNotHeard:
            return L.t("No workplace heard — pick one below.",
                       "কাজের জায়গা শুনতে পাইনি — নিচে বেছে নাও।")
        case .extraTimesIgnored:
            return L.t("More than two times heard — used the first two.",
                       "দুইটার বেশি সময় শুনেছি — প্রথম দুইটা নেওয়া হয়েছে।")
        }
    }
}

/// Result of parsing one spoken/typed phrase. Plain values only:
/// building a draft `Shift` and linking it to a managed `Workplace`
/// auto-inserts it into SwiftData, so the parser must never do that.
struct ParsedShift {
    /// Start of the calendar day the shift belongs to.
    let date: Date
    let start: Date
    /// May fall on the next calendar day (overnight).
    let end: Date
    let breakMinutes: Int
    /// Leftover words that look like a workplace name, if any.
    let workplaceNameGuess: String?
    let rawText: String
    /// 0...1, rough. Below ~0.7 the confirm card should draw the eye.
    let confidence: Double
    let issues: [ParseIssue]
    let hasExplicitDate: Bool
    let hasExplicitTime: Bool
}

// MARK: - Workplace matching

/// Outcome of fuzzy-matching a heard workplace name against the saved
/// workplaces. Never silently pick a wrong one: close calls come back
/// `.ambiguous` and the confirm card flags them for the user.
enum WorkplaceMatch {
    case matched(Workplace, score: Double)
    case ambiguous([Workplace])
    case none

    /// Best-guess workplace to preselect in the picker, if any.
    var preselected: Workplace? {
        switch self {
        case .matched(let place, _): return place
        case .ambiguous(let places): return places.first
        case .none: return nil
        }
    }

    var isAmbiguous: Bool {
        if case .ambiguous = self { return true }
        return false
    }
}

// MARK: - Parser

/// Bangla-first natural-language shift parser, shared by in-app voice
/// and the AI text quick-add. Pure and synchronous; safe to call on
/// every keystroke/submit, creates no models.
///
/// Handles, among others:
///   "কাল বিকাল ৫টা থেকে ১০টা কনবিনি"      tomorrow 17:00–22:00
///   "আজ সকাল ৯টা থেকে বিকাল ৫টা, ব্রেক ৩০ মিনিট"
///   "রাত ১০টা থেকে ২টা"                     22:00–02:00 overnight
///   "পরশু সাড়ে পাঁচটা থেকে সাড়ে দশটা"      17:30–22:30 (guessed PM)
///   "শুক্রবার বিকেল পাঁচটা থেকে দশটা লসন"
///   "২৮ তারিখ 17:00-22:00" / "Dec 28 5pm-10pm" / "28/12 5-10"
///   "kal bikal 5 theke 10 konbini" / "tomorrow 17-22 break 30"
enum ShiftParser {

    // MARK: Public API

    /// Parse `raw`. Relative days (আজ/কাল/…) are relative to `now`;
    /// when no day is mentioned the shift lands on `defaultDay`
    /// (e.g. the calendar day Quick Add was opened for) or today.
    static func parse(_ raw: String, now: Date = Date(),
                      defaultDay: Date? = nil) -> ParsedShift {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var issues: [ParseIssue] = []
        var confidence = 1.0

        // Working copy: every consumed span is blanked with spaces
        // (same UTF-16 length, so recorded ranges stay valid) and
        // whatever words remain at the end are the workplace guess.
        let work = NSMutableString(string: normalize(raw))

        let breakMinutes = extractBreak(work)

        let explicitDay = extractDate(work, today: today, cal: cal)
        let day = explicitDay ?? cal.startOfDay(for: defaultDay ?? today)
        if explicitDay == nil {
            issues.append(.noDate)
            confidence -= 0.15
        }

        let mentions = extractTimes(work)
        if mentions.count > 2 { issues.append(.extraTimesIgnored) }

        let startMinutes: Int
        let endMinutes: Int // may be >= 1440 for overnight
        var ambiguous = false
        switch mentions.count {
        case 0:
            startMinutes = 17 * 60
            endMinutes = 22 * 60
            issues.append(.noTime)
            confidence -= 0.4
        case 1:
            let only = mentions[0]
            let best = candidates(for: only)
                .min(by: { startPrior($0) < startPrior($1) }) ?? 17 * 60
            startMinutes = best
            endMinutes = best + 5 * 60
            ambiguous = isAmbiguous(only)
            issues.append(.onlyStartTime)
            confidence -= 0.25
        default:
            let resolved = resolvePair(mentions[0], mentions[1])
            startMinutes = resolved.start
            endMinutes = resolved.end
            ambiguous = resolved.ambiguous
        }
        if ambiguous {
            issues.append(.ambiguousAmPm)
            confidence -= 0.15
        }
        if endMinutes >= 1440 {
            issues.append(.overnight)
        }

        let start = cal.date(byAdding: .minute, value: startMinutes, to: day) ?? day
        let end = cal.date(byAdding: .minute, value: endMinutes, to: day) ?? day

        let guess = workplaceGuess(from: work)
        if guess == nil {
            issues.append(.workplaceNotHeard)
            confidence -= 0.1
        }

        return ParsedShift(
            date: day,
            start: start,
            end: end,
            breakMinutes: breakMinutes,
            workplaceNameGuess: guess,
            rawText: raw,
            confidence: min(1, max(0.05, confidence)),
            issues: issues,
            hasExplicitDate: explicitDay != nil,
            hasExplicitTime: !mentions.isEmpty)
    }

    /// Fuzzy-match a heard name against saved workplaces.
    /// A single saved workplace is always the match (the confirm card
    /// still shows it); otherwise the top score must clear a bar and
    /// beat the runner-up, else `.ambiguous` / `.none`.
    static func matchWorkplace(guess: String?,
                               in workplaces: [Workplace]) -> WorkplaceMatch {
        if workplaces.count == 1, let only = workplaces.first {
            return .matched(only, score: guess == nil ? 0.5 : 1)
        }
        guard let guess, !guess.isEmpty, !workplaces.isEmpty else { return .none }

        let scored = workplaces
            .map { (place: $0, score: matchScore(guess: guess, name: $0.name)) }
            .sorted { $0.score > $1.score }
        guard let top = scored.first, top.score >= 0.4 else { return .none }
        let runnerUp = scored.dropFirst().first
        if top.score >= 0.55, (runnerUp?.score ?? 0) < top.score - 0.15 {
            return .matched(top.place, score: top.score)
        }
        let close = scored.filter { $0.score >= 0.4 && $0.score >= top.score - 0.15 }
        if close.count > 1 {
            return .ambiguous(close.map { $0.place })
        }
        return top.score >= 0.55 ? .matched(top.place, score: top.score) : .none
    }

    // MARK: Normalization

    /// Bangla digits → ASCII, Latin lowercased, punctuation that can
    /// never be part of a time/date turned into spaces. `:` `/` `-`
    /// survive for "17:00", "28/12", "5-10".
    private static func normalize(_ raw: String) -> String {
        let banglaDigits: [Character: Character] = [
            "০": "0", "১": "1", "২": "2", "৩": "3", "৪": "4",
            "৫": "5", "৬": "6", "৭": "7", "৮": "8", "৯": "9"
        ]
        var out = ""
        out.reserveCapacity(raw.count)
        for ch in raw.lowercased() {
            if let digit = banglaDigits[ch] {
                out.append(digit)
            } else if "।,;!?()[]{}\"".contains(ch) {
                out.append(" ")
            } else if ch == "–" || ch == "—" || ch == "~" {
                out.append("-")
            } else {
                out.append(ch)
            }
        }
        return out
    }

    // MARK: Regex plumbing (blanking consumed spans)

    private static func matches(_ pattern: String,
                                in work: NSMutableString) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.caseInsensitive])
        else { return [] }
        return regex.matches(in: work as String,
                             range: NSRange(location: 0, length: work.length))
    }

    private static func firstMatch(_ pattern: String,
                                   in work: NSMutableString) -> NSTextCheckingResult? {
        matches(pattern, in: work).first
    }

    private static func group(_ result: NSTextCheckingResult, _ index: Int,
                              in work: NSMutableString) -> String? {
        guard index < result.numberOfRanges else { return nil }
        let range = result.range(at: index)
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        return work.substring(with: range)
    }

    private static func blank(_ range: NSRange, in work: NSMutableString) {
        guard range.location != NSNotFound, range.length > 0,
              range.location + range.length <= work.length else { return }
        work.replaceCharacters(in: range,
                               with: String(repeating: " ", count: range.length))
    }

    private static func blank(_ result: NSTextCheckingResult, in work: NSMutableString) {
        blank(result.range, in: work)
    }

    // MARK: Number words

    /// Bangla number words 1...31 (times use 1...12, dates the rest).
    private static let banglaNumbers: [String: Int] = [
        "এক": 1, "দুই": 2, "তিন": 3, "চার": 4, "পাঁচ": 5, "ছয়": 6,
        "সাত": 7, "আট": 8, "নয়": 9, "দশ": 10, "এগারো": 11, "বারো": 12,
        "তেরো": 13, "চৌদ্দ": 14, "পনেরো": 15, "ষোলো": 16, "সতেরো": 17,
        "আঠারো": 18, "উনিশ": 19, "বিশ": 20, "একুশ": 21, "বাইশ": 22,
        "তেইশ": 23, "চব্বিশ": 24, "পঁচিশ": 25, "ছাব্বিশ": 26, "সাতাশ": 27,
        "আটাশ": 28, "ঊনত্রিশ": 29, "ত্রিশ": 30, "একত্রিশ": 31,
        "চল্লিশ": 40, "পঁয়তাল্লিশ": 45, "পঞ্চাশ": 50, "ষাট": 60
    ]

    /// Longest-first so e.g. পনেরো wins over পাঁচ-style prefixes.
    private static func alternation(_ words: [String]) -> String {
        words.sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
    }

    private static var timeWordAlternation: String {
        alternation(banglaNumbers.filter { $0.value <= 12 }.map { $0.key })
    }

    // MARK: Break

    private static func extractBreak(_ work: NSMutableString) -> Int {
        // "আধা ঘণ্টা ব্রেক" / "half hour break" = 30, "1 ঘণ্টা ব্রেক" = 60.
        if let m = firstMatch(#"(আধা|আধ)\s*ঘণ্টা\s*(ব্রেক|বিরতি)?|(ব্রেক|বিরতি|break)\s*(আধা|আধ)\s*ঘণ্টা|half\s*hour\s*break|break\s*half\s*hour"#, in: work) {
            blank(m, in: work)
            return 30
        }
        if let m = firstMatch(#"(?<!\d)(\d{1,2})\s*(ঘণ্টা|hours?|hrs?)\s*(ব্রেক|বিরতি|break)|(ব্রেক|বিরতি|break)\s*(\d{1,2})\s*(ঘণ্টা|hours?|hrs?)"#, in: work),
           let hours = Int(group(m, 1, in: work) ?? group(m, 5, in: work) ?? "") {
            blank(m, in: work)
            return min(240, hours * 60)
        }
        if let m = firstMatch(#"(এক)\s*ঘণ্টা\s*(ব্রেক|বিরতি)|(ব্রেক|বিরতি)\s*(এক)\s*ঘণ্টা"#, in: work) {
            blank(m, in: work)
            return 60
        }
        // "ব্রেক ৩০ (মিনিট)" / "break 30" / "30 মিনিট ব্রেক" / "30 min break".
        // A bare "30 মিনিট" in a shift phrase is a break too.
        // The lookbehinds keep "৫টা ৩০ মিনিট" (5:30) from being read
        // as a 30-minute break.
        if let m = firstMatch(#"(ব্রেক|বিরতি|break)\s*(\d{1,3})\s*(মিনিট|minutes?|mins?|m)?|(?<!টা)(?<!টা )(?<!\d)(\d{1,3})\s*(মিনিট|minutes?|mins?)\s*(ব্রেক|বিরতি|break)?"#, in: work),
           let value = Int(group(m, 2, in: work) ?? group(m, 4, in: work) ?? "") {
            blank(m, in: work)
            return min(240, max(0, value))
        }
        // "ব্রেক ত্রিশ মিনিট" — number word.
        let words = alternation(["দশ", "পনেরো", "বিশ", "ত্রিশ", "পঁয়তাল্লিশ", "ষাট"])
        if let m = firstMatch("(ব্রেক|বিরতি|break)\\s*(\(words))\\s*(মিনিট)?|(\(words))\\s*মিনিট\\s*(ব্রেক|বিরতি)?", in: work),
           let word = group(m, 2, in: work) ?? group(m, 4, in: work),
           let value = banglaNumbers[word] {
            blank(m, in: work)
            return value
        }
        return 0
    }

    // MARK: Date

    private static func extractDate(_ work: NSMutableString,
                                    today: Date, cal: Calendar) -> Date? {
        func day(_ offset: Int) -> Date {
            cal.date(byAdding: .day, value: offset, to: today) ?? today
        }
        /// Explicit month/day with no year: this year, rolled forward
        /// if already past (shift-adding is future-oriented).
        func monthDay(_ month: Int, _ dayOfMonth: Int, year: Int? = nil) -> Date? {
            guard (1...12).contains(month), (1...31).contains(dayOfMonth) else { return nil }
            let y = year ?? cal.component(.year, from: today)
            guard var date = cal.date(from: DateComponents(year: y, month: month,
                                                           day: dayOfMonth)) else { return nil }
            date = cal.startOfDay(for: date)
            // Reject overflow like Feb 31 rolling into March.
            guard cal.component(.month, from: date) == month,
                  cal.component(.day, from: date) == dayOfMonth else { return nil }
            if year == nil, date < today {
                date = cal.date(byAdding: .year, value: 1, to: date) ?? date
            }
            return date
        }

        // ISO: 2026-12-28
        if let m = firstMatch(#"(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)"#, in: work),
           let y = Int(group(m, 1, in: work) ?? ""),
           let mo = Int(group(m, 2, in: work) ?? ""),
           let d = Int(group(m, 3, in: work) ?? ""),
           let date = monthDay(mo, d, year: y) {
            blank(m, in: work)
            return date
        }
        // Slash: 28/12 (day/month; swapped only if that can't be a day)
        if let m = firstMatch(#"(?<!\d)(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?(?!\d)"#, in: work),
           let a = Int(group(m, 1, in: work) ?? ""),
           let b = Int(group(m, 2, in: work) ?? "") {
            var year = Int(group(m, 3, in: work) ?? "")
            if let y = year, y < 100 { year = 2000 + y }
            let date = a > 12 ? monthDay(b, a, year: year)
                : (b > 12 ? monthDay(a, b, year: year) : monthDay(b, a, year: year))
            if let date {
                blank(m, in: work)
                return date
            }
        }
        // Month names: "Dec 28" / "28 December" / "২৮ ডিসেম্বর" / "ডিসেম্বর ২৮"
        let months: [(Int, [String])] = [
            (1, ["january", "jan", "জানুয়ারি"]), (2, ["february", "feb", "ফেব্রুয়ারি"]),
            (3, ["march", "mar", "মার্চ"]), (4, ["april", "apr", "এপ্রিল"]),
            (5, ["may", "মে"]), (6, ["june", "jun", "জুন"]),
            (7, ["july", "jul", "জুলাই"]), (8, ["august", "aug", "আগস্ট"]),
            (9, ["september", "sept", "sep", "সেপ্টেম্বর"]),
            (10, ["october", "oct", "অক্টোবর"]), (11, ["november", "nov", "নভেম্বর"]),
            (12, ["december", "dec", "ডিসেম্বর"])
        ]
        let monthAlt = alternation(months.flatMap { $0.1 })
        let monthNumber: [String: Int] = Dictionary(
            uniqueKeysWithValues: months.flatMap { pair in pair.1.map { ($0, pair.0) } })
        if let m = firstMatch("(?<![\\p{L}\\p{M}])(\(monthAlt))\\.?\\s*(\\d{1,2})(?:\\s*(?:তারিখ|tarikh))?(?!\\d)", in: work),
           let month = monthNumber[group(m, 1, in: work) ?? ""],
           let d = Int(group(m, 2, in: work) ?? ""),
           let date = monthDay(month, d) {
            blank(m, in: work)
            return date
        }
        if let m = firstMatch("(?<!\\d)(\\d{1,2})\\s*(?:তারিখ\\s*)?(\(monthAlt))(?![\\p{L}\\p{M}])", in: work),
           let d = Int(group(m, 1, in: work) ?? ""),
           let month = monthNumber[group(m, 2, in: work) ?? ""],
           let date = monthDay(month, d) {
            blank(m, in: work)
            return date
        }
        // "২৮ তারিখ" / "28 tarikh" / "আটাশ তারিখ": this month, else next.
        let dayWordAlt = alternation(banglaNumbers.filter { $0.value <= 31 }.map { $0.key })
        var tarikhDay: Int?
        if let m = firstMatch(#"(?<!\d)(\d{1,2})\s*(তারিখ|tarikh|tarik)(?![\p{L}\p{M}])"#, in: work) {
            tarikhDay = Int(group(m, 1, in: work) ?? "")
            if tarikhDay != nil { blank(m, in: work) }
        } else if let m = firstMatch("(?<![\\p{L}\\p{M}])(\(dayWordAlt))\\s*(তারিখ)(?![\\p{L}\\p{M}])", in: work) {
            tarikhDay = banglaNumbers[group(m, 1, in: work) ?? ""]
            if tarikhDay != nil { blank(m, in: work) }
        }
        if let d = tarikhDay, (1...31).contains(d) {
            let thisMonth = cal.component(.month, from: today)
            if let date = monthDay(thisMonth, d) { return date }
        }
        // Relative days. Longest forms first so আগামীকাল/গতকাল are
        // not eaten by the plain কাল rule.
        let relative: [(Int, String)] = [
            (2, #"পরশুদিন|পরশু|poroshu|day after tomorrow"#),
            (1, #"আগামীকাল|কালকে|কাল|kalke|kal|tomorrow"#),
            (0, #"আজকে|আজ|ajke|aj|today"#),
            (-1, #"গতকাল|গত কাল|yesterday"#)
        ]
        for (offset, pattern) in relative {
            if let m = firstMatch("(?<![\\p{L}\\p{M}])(?:\(pattern))(?![\\p{L}\\p{M}])", in: work) {
                blank(m, in: work)
                return day(offset)
            }
        }
        // Weekdays: next occurrence, today counts ("শুক্রবার" said on
        // Friday means today; "আগামী শুক্রবার"/"next friday" +7 then).
        let weekdays: [(Int, [String])] = [ // Calendar weekday: 1 = Sun
            (1, ["রবিবার", "sunday", "sun", "robibar"]),
            (2, ["সোমবার", "monday", "mon", "sombar"]),
            (3, ["মঙ্গলবার", "tuesday", "tue", "tues", "mongolbar"]),
            (4, ["বুধবার", "wednesday", "wed", "budhbar"]),
            (5, ["বৃহস্পতিবার", "thursday", "thu", "thur", "thurs", "brihospotibar"]),
            (6, ["শুক্রবার", "friday", "fri", "shukrobar", "sukrobar"]),
            (7, ["শনিবার", "saturday", "sat", "shonibar", "sonibar"])
        ]
        let weekdayAlt = alternation(weekdays.flatMap { $0.1 })
        let weekdayNumber: [String: Int] = Dictionary(
            uniqueKeysWithValues: weekdays.flatMap { pair in pair.1.map { ($0, pair.0) } })
        // The lookahead keeps Banglish "sat ta" (seven o'clock) from
        // being read as Saturday.
        if let m = firstMatch("(?<![\\p{L}\\p{M}])(আগামী|next)?\\s*(\(weekdayAlt))(?![\\p{L}\\p{M}])(?!\\s*(?:ta|tay)(?![a-z]))", in: work),
           let target = weekdayNumber[group(m, 2, in: work) ?? ""] {
            let isNext = group(m, 1, in: work) != nil
            blank(m, in: work)
            let current = cal.component(.weekday, from: today)
            var delta = (target - current + 7) % 7
            if delta == 0, isNext { delta = 7 }
            return day(delta)
        }
        return nil
    }

    // MARK: Times

    private enum Daypart {
        case dawn, morning, noon, afternoon, evening, night, midnight

        /// 12-hour clock hour → 24-hour hour under this daypart.
        func hour24(_ hour: Int) -> Int {
            switch self {
            case .dawn: return hour == 12 ? 0 : hour          // ভোর ৫ = 05
            case .morning: return hour                        // সকাল ৯ = 09, ১২ = 12
            case .noon: return hour == 12 || hour > 6 ? hour : hour + 12 // দুপুর ২ = 14
            case .afternoon: return hour == 12 ? 12 : hour + 12          // বিকাল ৫ = 17
            case .evening: return hour == 12 ? 12 : hour + 12            // সন্ধ্যা ৭ = 19
            case .night:                                      // রাত ১০ = 22, রাত ২ = 02
                if hour == 12 { return 0 }
                return hour >= 5 ? hour + 12 : hour
            case .midnight: return hour == 12 ? 0 : hour
            }
        }
    }

    private struct TimeMention {
        var hour: Int          // as spoken, 0...24
        var minute: Int
        var meridiem: Bool?    // true = PM, false = AM, nil = unsaid
        var daypart: Daypart?
        var range: NSRange
    }

    private static let daypartPatterns: [(Daypart, String)] = [
        (.midnight, "মধ্যরাত|midnight"),
        (.dawn, "ভোরে|ভোর|bhor|dawn"),
        (.morning, "সকালে|সকাল|sokal|morning"),
        (.noon, "দুপুরে|দুপুর|dupur|noon|midday"),
        (.afternoon, "বিকালে|বিকেলে|বিকাল|বিকেল|bikal|bikel|afternoon"),
        (.evening, "সন্ধ্যায়|সন্ধ্যা|সন্ধে|sondha|sondhe|evening"),
        (.night, "রাতে|রাত|raat|night|rat")
    ]

    private static func extractTimes(_ work: NSMutableString) -> [TimeMention] {
        // Record daypart positions first (blanking preserves length,
        // so ranges stay valid) for proximity association below.
        var dayparts: [(part: Daypart, range: NSRange)] = []
        for (part, pattern) in daypartPatterns {
            for m in matches("(?<![\\p{L}\\p{M}])(?:\(pattern))(?![\\p{L}\\p{M}])", in: work) {
                dayparts.append((part, m.range))
            }
        }
        dayparts.sort { $0.range.location < $1.range.location }
        // Drop overlaps (মধ্যরাত also contains রাত).
        var keptDayparts: [(part: Daypart, range: NSRange)] = []
        for entry in dayparts {
            let overlaps = keptDayparts.contains {
                NSIntersectionRange($0.range, entry.range).length > 0
            }
            if !overlaps { keptDayparts.append(entry) }
        }

        var mentions: [TimeMention] = []
        func add(hour: Int, minute: Int, meridiem: Bool?, range: NSRange) {
            guard (0...24).contains(hour), (0...59).contains(minute) else { return }
            mentions.append(TimeMention(hour: hour, minute: minute,
                                        meridiem: meridiem, daypart: nil, range: range))
        }
        func meridiem(_ text: String?) -> Bool? {
            guard let text else { return nil }
            return text == "pm" ? true : false
        }

        // 1. Ranges: "5-10", "17:00-22:00", "5pm-10pm", "৫টা-১০টা",
        //    "5 theke 10", "৫ থেকে ১০", "5 to 10".
        let rangePatterns = [
            #"(?<!\d)(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:টা|টায়)?\s*-\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:টা|টায়)?(?!\d)"#,
            #"(?<!\d)(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:টা|টায়)?\s*(?:থেকে|theke|to|পর্যন্ত|porjonto)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:টা|টায়)?(?!\d)"#
        ]
        for pattern in rangePatterns where mentions.isEmpty {
            if let m = firstMatch(pattern, in: work),
               let h1 = Int(group(m, 1, in: work) ?? ""),
               let h2 = Int(group(m, 4, in: work) ?? "") {
                let mer1 = meridiem(group(m, 3, in: work))
                let mer2 = meridiem(group(m, 6, in: work))
                // "5-10pm" / "5pm-10": the said meridiem covers both.
                add(hour: h1, minute: Int(group(m, 2, in: work) ?? "") ?? 0,
                    meridiem: mer1 ?? mer2, range: m.range)
                add(hour: h2, minute: Int(group(m, 5, in: work) ?? "") ?? 0,
                    meridiem: mer2 ?? mer1, range: m.range)
                blank(m, in: work)
            }
        }

        if mentions.count < 2 {
            // 2. Word-number times with halves/quarters:
            //    "সাড়ে পাঁচটা" 5:30, "সোয়া পাঁচ" 5:15, "পৌনে পাঁচ" 4:45,
            //    "দেড়টা" 1:30, "আড়াইটা" 2:30, "বিকেল পাঁচটা" 5:00.
            // Lookahead: "একটা শিফট" is "a shift", not 1 o'clock.
            let wordPattern = "(?<![\\p{L}\\p{M}])(সাড়ে|সোয়া|পৌনে)?\\s*(\(timeWordAlternation))\\s*(টা|টায়|টার)?(?!\\s*(?:শিফট|কাজ))"
            for m in matches(wordPattern, in: work) {
                let prefix = group(m, 1, in: work)
                let suffix = group(m, 3, in: work)
                guard prefix != nil || suffix != nil,
                      let base = banglaNumbers[group(m, 2, in: work) ?? ""] else { continue }
                var hour = base
                var minute = 0
                switch prefix {
                case "সাড়ে": minute = 30
                case "সোয়া": minute = 15
                case "পৌনে": hour = base - 1; minute = 45
                default: break
                }
                if hour == 0 { hour = 12 }
                add(hour: hour, minute: minute, meridiem: nil, range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            for m in matches(#"(?<![\p{L}\p{M}])(দেড়|আড়াই)\s*(টা|টায়|টার)?"#, in: work) {
                let isHalfPastOne = group(m, 1, in: work) == "দেড়"
                add(hour: isHalfPastOne ? 1 : 2, minute: 30,
                    meridiem: nil, range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            // "সাড়ে ৫টা" / "সোয়া 5" / "পৌনে ৫" with digits.
            for m in matches(#"(সাড়ে|সোয়া|পৌনে)\s*(\d{1,2})\s*(টা|টায়)?"#, in: work) {
                guard let base = Int(group(m, 2, in: work) ?? "") else { continue }
                var hour = base
                var minute = 0
                switch group(m, 1, in: work) {
                case "সাড়ে": minute = 30
                case "সোয়া": minute = 15
                case "পৌনে": hour = base - 1; minute = 45
                default: break
                }
                if hour == 0 { hour = 12 }
                add(hour: hour, minute: minute, meridiem: nil, range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            // 3. "৫টা ৩০" (hour টা minutes), then plain "৫টা/১০টায়",
            //    "17:00", "5:30pm", "5pm".
            for m in matches(#"(?<!\d)(\d{1,2})\s*(?:টা|টায়)\s+(\d{2})(?!\d)"#, in: work) {
                guard let h = Int(group(m, 1, in: work) ?? ""),
                      let min = Int(group(m, 2, in: work) ?? ""), min <= 59 else { continue }
                add(hour: h, minute: min, meridiem: nil, range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            for m in matches(#"(?<!\d)(\d{1,2}):(\d{2})\s*(am|pm|টা|টায়)?(?!\d)"#, in: work) {
                guard let h = Int(group(m, 1, in: work) ?? ""),
                      let min = Int(group(m, 2, in: work) ?? "") else { continue }
                add(hour: h, minute: min,
                    meridiem: meridiem(group(m, 3, in: work)), range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            for m in matches(#"(?<!\d)(\d{1,2})\s*(টা|টায়|টার)(?![\p{L}\p{M}])"#, in: work) {
                guard let h = Int(group(m, 1, in: work) ?? "") else { continue }
                add(hour: h, minute: 0, meridiem: nil, range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            for m in matches(#"(?<!\d)(\d{1,2})\s*(am|pm)(?![a-z])"#, in: work) {
                guard let h = Int(group(m, 1, in: work) ?? "") else { continue }
                add(hour: h, minute: 0,
                    meridiem: meridiem(group(m, 2, in: work)), range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            // English/Banglish number words: "five pm", "pach ta".
            let latinWords: [String: Int] = [
                "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
                "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
                "eleven": 11, "twelve": 12,
                "ek": 1, "dui": 2, "tin": 3, "char": 4, "pach": 5,
                "panch": 5, "choy": 6, "sat": 7, "aat": 8, "noy": 9,
                "dosh": 10, "egaro": 11, "baro": 12
            ]
            let alt = alternation(Array(latinWords.keys))
            for m in matches("(?<![a-z])(\(alt))\\s*(am|pm|o'clock|ta|tay)(?![a-z])", in: work) {
                guard let h = latinWords[group(m, 1, in: work) ?? ""] else { continue }
                let suffix = group(m, 2, in: work)
                add(hour: h, minute: 0,
                    meridiem: (suffix == "am" || suffix == "pm") ? meridiem(suffix) : nil,
                    range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            // 4. Bare digit glued to a daypart: "বিকাল ৫", "bikal 5".
            let daypartAlt = daypartPatterns.map { $0.1 }.joined(separator: "|")
            for m in matches("(?<![\\p{L}\\p{M}])(?:\(daypartAlt))\\s*(\\d{1,2})(?::(\\d{2}))?(?!\\d)", in: work) {
                guard let h = Int(group(m, 1, in: work) ?? "") else { continue }
                add(hour: h, minute: Int(group(m, 2, in: work) ?? "") ?? 0,
                    meridiem: nil, range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            // 5. Bare digit after a connector: "থেকে ১০", "until 10",
            //    "at 5". (Range form was handled in step 1.)
            for m in matches(#"(?:থেকে|পর্যন্ত|theke|porjonto|from|until|to|at)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?!\d)"#, in: work) {
                guard let h = Int(group(m, 1, in: work) ?? "") else { continue }
                add(hour: h, minute: Int(group(m, 2, in: work) ?? "") ?? 0,
                    meridiem: meridiem(group(m, 3, in: work)), range: m.range)
                blank(m, in: work)
                if mentions.count >= 2 { break }
            }
        }
        if mentions.count < 2 {
            // 6. Two bare numbers side by side: "tomorrow 5 10 konbini".
            if mentions.isEmpty,
               let m = firstMatch(#"(?<!\d)(\d{1,2})\s+(\d{1,2})(?!\d)"#, in: work),
               let h1 = Int(group(m, 1, in: work) ?? ""),
               let h2 = Int(group(m, 2, in: work) ?? ""),
               h1 <= 23, h2 <= 23 {
                add(hour: h1, minute: 0, meridiem: nil, range: m.range)
                add(hour: h2, minute: 0, meridiem: nil, range: m.range)
                blank(m, in: work)
            }
        }

        // Order by appearance, then attach each daypart to its single
        // nearest time: usually just before ("বিকাল ৫টা"), sometimes
        // after ("৫টা বিকালে"). One daypart must not colour both ends
        // ("সকাল নয়টা থেকে পাঁচটা" ends 17:00, not 05:00) — the other
        // end is resolved by the pair scoring instead.
        mentions.sort { $0.range.location < $1.range.location }
        for entry in keptDayparts {
            var bestIndex: Int?
            var bestDistance = Int.max
            for index in mentions.indices where mentions[index].meridiem == nil {
                let range = mentions[index].range
                let distance: Int
                if entry.range.location + entry.range.length <= range.location {
                    distance = range.location - (entry.range.location + entry.range.length)
                    guard distance <= 18 else { continue }
                } else if entry.range.location >= range.location + range.length {
                    distance = entry.range.location - (range.location + range.length)
                    guard distance <= 10 else { continue }
                } else {
                    distance = 0 // daypart inside the matched span
                }
                // Strict <: ties (range mentions share a span) go to
                // the start time, e.g. "বিকাল ৫-১০" colours the ৫.
                if distance < bestDistance {
                    bestDistance = distance
                    bestIndex = index
                }
            }
            if let bestIndex, mentions[bestIndex].daypart == nil {
                mentions[bestIndex].daypart = entry.part
            }
        }

        // Blank daypart words so they don't pollute the workplace guess.
        for entry in keptDayparts { blank(entry.range, in: work) }
        return mentions
    }

    /// Possible minutes-from-midnight for one mention. One entry when
    /// the hour is unambiguous (24h, am/pm, or a daypart word), two
    /// (AM/PM) when it was just a bare 1...12.
    private static func candidates(for mention: TimeMention) -> [Int] {
        let h = mention.hour
        let m = mention.minute
        if h > 12 { return [h * 60 + m] }          // 13...24, 24h clock
        if h == 0 { return [m] }
        if let isPM = mention.meridiem {
            return [(h % 12 + (isPM ? 12 : 0)) * 60 + m]
        }
        if let daypart = mention.daypart {
            return [daypart.hour24(h) * 60 + m]
        }
        if h == 12 { return [12 * 60 + m, m] }      // noon or midnight
        return [h * 60 + m, (h + 12) * 60 + m]
    }

    private static func isAmbiguous(_ mention: TimeMention) -> Bool {
        candidates(for: mention).count > 1
    }

    /// How unlikely a baito shift starts at this time (lower = likelier).
    /// Only breaks AM/PM ties: "5-10" → 17–22, "9-5" → 09–17.
    private static func startPrior(_ minutes: Int) -> Double {
        switch minutes / 60 {
        case 0...4: return 30
        case 5: return 14
        case 6: return 10
        case 7: return 6
        case 8: return 2
        case 9, 10: return 0
        case 11: return 2
        case 12: return 6
        case 13...16: return 2
        case 17...19: return 0
        case 20: return 2
        case 21: return 6
        case 22: return 8
        default: return 14 // 23
        }
    }

    private static func endPrior(_ minutes: Int) -> Double {
        switch (minutes / 60) % 24 {
        case 0: return 4
        case 1...4: return 8
        case 5: return 10
        case 6...11: return 6
        default: return 0
        }
    }

    /// Pick the AM/PM reading of a start/end pair that makes the most
    /// plausible shift: sane duration first, typical baito hours next.
    /// End at/before start rolls to the next day (overnight).
    private static func resolvePair(_ first: TimeMention, _ second: TimeMention)
        -> (start: Int, end: Int, ambiguous: Bool) {
        var best: (start: Int, end: Int, score: Double)?
        for start in candidates(for: first) {
            for endBase in candidates(for: second) {
                for end in [endBase, endBase + 1440] {
                    let duration = end - start
                    guard duration > 0, duration <= 16 * 60 else { continue }
                    var score = startPrior(start) + endPrior(end)
                    if duration < 120 { score += 30 }
                    if duration > 600 { score += Double(duration - 600) / 10 }
                    // Tiny nudge so exact ties prefer the AM reading.
                    if start >= 12 * 60 { score += 0.5 }
                    if best == nil || score < best!.score {
                        best = (start, end, score)
                    }
                }
            }
        }
        if let best {
            return (best.start, best.end,
                    isAmbiguous(first) || isAmbiguous(second))
        }
        // Degenerate pair (e.g. same explicit time twice): 5h shift.
        let start = candidates(for: first).first ?? 17 * 60
        return (start, start + 5 * 60, isAmbiguous(first))
    }

    // MARK: Workplace guess (leftover words)

    private static func workplaceGuess(from work: NSMutableString) -> String? {
        // Filler/connectors that are never a workplace name.
        let filler = [
            "থেকে", "পর্যন্ত", "টা", "টায়", "টার", "শিফট", "কাজ", "আছে",
            "হবে", "করবো", "যাবো", "আমার", "আমি", "আমাকে", "যোগ", "করো",
            "দাও", "এর", "তে", "এ", "ও", "আর",
            "shift", "work", "working", "at", "from", "to", "until",
            "the", "a", "an", "on", "in", "add", "my", "me", "i",
            "have", "has", "please", "theke", "porjonto", "ase", "ache",
            "hobe", "kaj", "e", "te", "o'clock"
        ]
        for word in filler {
            for m in matches("(?<![\\p{L}\\p{M}])\(NSRegularExpression.escapedPattern(for: word))(?![\\p{L}\\p{M}])", in: work) {
                blank(m, in: work)
            }
        }
        let cleaned = (work as String)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        // Pure numbers left over are not a workplace.
        let hasLetter = cleaned.unicodeScalars.contains {
            CharacterSet.letters.contains($0)
        }
        return hasLetter && !cleaned.isEmpty ? cleaned : nil
    }

    // MARK: Matching score

    /// Alias groups so a Bangla-heard name can match an English/Japanese
    /// saved name and vice versa (কনবিনি ↔ Konbini ↔ コンビニ).
    private static let aliasGroups: [[String]] = [
        ["konbini", "কনবিনি", "কনভিনি", "コンビニ", "convenience"],
        ["restaurant", "রেস্টুরেন্ট", "রেস্তোরাঁ", "レストラン"],
        ["hotel", "হোটেল", "ホテル"],
        ["supermarket", "সুপারমার্কেট", "সুপার", "スーパー"],
        ["factory", "ফ্যাক্টরি", "কারখানা", "工場"],
        ["warehouse", "ওয়ারহাউস", "倉庫"],
        ["cafe", "ক্যাফে", "カフェ"],
        ["izakaya", "ইজাকায়া", "居酒屋"],
        ["lawson", "লসন", "ローソン"],
        ["seveneleven", "সেভেন", "セブンイレブン", "セブン"],
        ["familymart", "ফ্যামিলিমার্ট", "ファミリーマート", "ファミマ"],
        ["mcdonalds", "ম্যাকডোনাল্ডস", "マクドナルド"],
        ["kitchen", "কিচেন", "キッチン"],
        ["delivery", "ডেলিভারি", "配達"],
        ["cleaning", "ক্লিনিং", "清掃"],
        ["school", "স্কুল", "学校"],
        ["office", "অফিস", "オフィス"],
        ["shop", "দোকান", "ショップ"],
        ["store", "স্টোর", "ストア"],
        ["bar", "বার", "バー"]
    ]

    private static func normalizedName(_ name: String) -> String {
        name.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Tokens plus the canonical alias token for any group hit, so
    /// cross-script names share vocabulary before scoring.
    private static func expandedTokens(_ normalized: String) -> Set<String> {
        var tokens = Set(normalized.split(separator: " ").map(String.init))
        let squashed = normalized.replacingOccurrences(of: " ", with: "")
        for group in aliasGroups {
            let hit = group.contains { alias in
                tokens.contains(alias) || (alias.count >= 3 && squashed.contains(alias))
            }
            if hit, let canonical = group.first { tokens.insert(canonical) }
        }
        return tokens
    }

    private static func matchScore(guess: String, name: String) -> Double {
        let g = normalizedName(guess)
        let n = normalizedName(name)
        guard !g.isEmpty, !n.isEmpty else { return 0 }
        if g == n { return 1 }

        let gSquashed = g.replacingOccurrences(of: " ", with: "")
        let nSquashed = n.replacingOccurrences(of: " ", with: "")
        var best = 0.0
        if min(gSquashed.count, nSquashed.count) >= 3,
           gSquashed.contains(nSquashed) || nSquashed.contains(gSquashed) {
            best = max(best, 0.92)
        }

        let gTokens = expandedTokens(g)
        let nTokens = expandedTokens(n)
        let shared = gTokens.intersection(nTokens).count
        if shared > 0 {
            let containment = Double(shared) / Double(min(gTokens.count, nTokens.count))
            let jaccard = Double(shared) / Double(gTokens.union(nTokens).count)
            best = max(best, containment * 0.9, jaccard)
        }

        best = max(best, levenshteinRatio(gSquashed, nSquashed))
        for gt in gTokens {
            for nt in nTokens {
                best = max(best, levenshteinRatio(gt, nt) * 0.85)
            }
        }
        return best
    }

    private static func levenshteinRatio(_ a: String, _ b: String) -> Double {
        let x = Array(a.prefix(40))
        let y = Array(b.prefix(40))
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var previous = Array(0...y.count)
        var current = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1,
                                 previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        let distance = previous[y.count]
        return 1 - Double(distance) / Double(max(x.count, y.count))
    }
}
