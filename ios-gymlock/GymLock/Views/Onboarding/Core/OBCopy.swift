import Foundation

/// The words of every answer, in one place.
extension OnboardingAnswers.Life {
    var title: String {
        switch self {
        case .work: "Working full-time"
        case .study: "Studying"
        case .vary: "My schedule changes"
        case .family: "Caring for family"
        case .other: "Something else"
        }
    }

    var icon: OBIcon {
        switch self {
        case .work: .bag
        case .study: .cap
        case .vary: .cal
        case .family: .fam
        case .other: .dots
        }
    }

    /// How "too tired" sounds in this life.
    var tired: String {
        switch self {
        case .work: "I’m too tired after work"
        case .study: "I’m too tired after class"
        case .vary: "My plans keep changing"
        case .family: "I’m too tired by evening"
        case .other: "I’m too tired"
        }
    }
}

extension OnboardingAnswers.Pattern {
    var title: String {
        switch self {
        case .stop: "I start strong, then stop"
        case .putOff: "I keep putting it off"
        case .begin: "I’m just getting started"
        case .routine: "I go, but want a routine"
        }
    }

    var icon: OBIcon {
        switch self {
        case .stop: .trend
        case .putOff: .clock
        case .begin: .bars
        case .routine: .bell
        }
    }
}

extension OnboardingAnswers.Barrier {
    func title(life: OnboardingAnswers.Life?) -> String {
        switch self {
        case .later: "I tell myself I’ll go tomorrow"
        case .tired: (life ?? .other).tired
        case .snooze: "I hit snooze"
        case .scroll: "I start scrolling"
        case .other: "Other things come first"
        }
    }

    var icon: OBIcon {
        switch self {
        case .later: .cal
        case .tired: .bed
        case .snooze: .alarm
        case .scroll: .phone
        case .other: .list
        }
    }

    /// The same thing, said out loud at the moment it happens.
    var excuse: String {
        switch self {
        case .later: "“I’ll go tomorrow.”"
        case .tired: "“I’m too tired.”"
        case .snooze: "“Five more minutes.”"
        case .scroll: "“One more scroll.”"
        case .other: "“Something came up.”"
        }
    }
}

extension OnboardingAnswers.Why {
    var title: String {
        switch self {
        case .promise: "Keep promises to myself"
        case .strong: "Feel stronger"
        case .health: "Feel healthier"
        case .confidence: "Build confidence"
        case .time: "Have time for myself"
        }
    }

    var icon: OBIcon {
        switch self {
        case .promise: .hand
        case .strong: .bell
        case .health: .shield
        case .confidence: .star
        case .time: .sun
        }
    }

    /// Used when they do not write their own.
    var sentence: String {
        switch self {
        case .promise: "I want to keep my promises to myself."
        case .strong: "I want to feel stronger."
        case .health: "I want to feel healthier."
        case .confidence: "I want to feel confident."
        case .time: "I want time that is mine."
        }
    }

    /// Two ready sentences to start from.
    var starters: [String] {
        switch self {
        case .promise: ["I’d feel proud of myself again.", "I’d trust my own word."]
        case .strong: ["I’d stop feeling weak.", "I’d carry myself differently."]
        case .health: ["I’d wake up with energy.", "I’d be around for my family."]
        case .confidence: ["I’d like what I see in the mirror.", "I’d walk in like I belong."]
        case .time: ["I’d finally have an hour for me.", "I’d come home calmer."]
        }
    }
}

extension OnboardingAnswers {
    var barrierText: String { barrier?.title(life: life) ?? "" }

    /// "7:15 AM", in the user's own clock style.
    static func clock(_ minutes: Int) -> String {
        // iOS puts a very thin space before AM, which closes up in bold type.
        time(minutes).displayString.replacingOccurrences(of: "\u{202F}", with: "\u{00A0}")
    }

    /// "7:15" and "AM", so the second part can be smaller. A 24-hour clock has
    /// no second part.
    static func clockParts(_ minutes: Int) -> (time: String, half: String) {
        let text = clock(minutes)
        let pieces = text.split(whereSeparator: { $0 == " " || $0 == "\u{202F}" || $0 == "\u{00A0}" })
        guard pieces.count == 2, let digits = pieces.first(where: { $0.contains(where: \.isNumber) }),
              let half = pieces.first(where: { !$0.contains(where: \.isNumber) })
        else { return (text, "") }
        return (String(digits), String(half))
    }

    /// "7 hr 45 min"
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    /// The gym days in as few words as possible.
    var daysText: String {
        let days = orderedDays
        guard days.count < 7 else { return "Every day" }
        let all = Weekday.allCases
        let places = days.compactMap { all.firstIndex(of: $0) }
        let isRun = zip(places, places.dropFirst()).allSatisfy { $1 == $0 + 1 }
        if days.count == 6, !isRun, let missing = all.first(where: { !self.days.contains($0) }) {
            return "Every day but \(missing.obShort)"
        }
        if days.count > 2, isRun, let first = days.first, let last = days.last {
            return "\(first.obShort) to \(last.obShort)"
        }
        return days.map(\.obShort).joined(separator: ", ")
    }

    /// "today", "tomorrow", "Monday", for the middle of a sentence.
    func nextDayInSentence() -> String {
        let day = nextDayName()
        return day == "Today" || day == "Tomorrow" ? day.lowercased() : day
    }
}

extension Weekday {
    private var date: Date {
        // 4 January 1970 was a Sunday, and `rawValue` counts from Sunday.
        Date(timeIntervalSince1970: TimeInterval((3 + rawValue - 1) * 86_400 + 43_200))
    }

    var obShort: String { date.formatted(Self.style.weekday(.abbreviated)) }
    var obFull: String { date.formatted(Self.style.weekday(.wide)) }

    private static var style: Date.FormatStyle {
        var style = Date.FormatStyle(locale: Locale(identifier: "en_US"))
        style.timeZone = TimeZone(identifier: "UTC") ?? .current
        return style
    }
}
