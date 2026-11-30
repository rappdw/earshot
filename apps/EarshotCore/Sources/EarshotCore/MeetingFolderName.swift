import Foundation

public struct MeetingFolderName: Sendable, Hashable, CustomStringConvertible {
    public let year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int
    /// The part after the stamp's "_", verbatim; nil when there is none.
    public let slug: String?
    public static let maxSlugLength = 200

    /// The CLI's slug rule, then capped. "" means no slug.
    public static func slug(for title: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in title.unicodeScalars {
            switch scalar.value {
            case 0x00..<0x20: continue
            case 0x41...0x5A: out.append(Unicode.Scalar(scalar.value + 0x20) ?? scalar)
            case 0x20: out.append("-")
            case 0x61...0x7A, 0x30...0x39, 0x2D, 0x5F: out.append(scalar)
            default: continue
            }
            if out.count >= maxSlugLength { break }
        }
        return String(out)
    }

    private init(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, slug: String?) {
        self.year = year; self.month = month; self.day = day
        self.hour = hour; self.minute = minute; self.second = second
        self.slug = slug
    }

    /// Stamp of `date` in `timeZone`, plus "_" + slug(for: title) when non-empty.
    public init(startedAt date: Date, title: String?, timeZone: TimeZone) {
        let stamp = MeetingTime.folderStamp(date, timeZone: timeZone)
        // The stamp is built here, so parsing it back cannot fail.
        let parsed = MeetingFolderName(parsing: stamp)
        let s = title.map(MeetingFolderName.slug(for:)) ?? ""
        self.init(year: parsed?.year ?? 0, month: parsed?.month ?? 0, day: parsed?.day ?? 0,
                  hour: parsed?.hour ?? 0, minute: parsed?.minute ?? 0, second: parsed?.second ?? 0,
                  slug: s.isEmpty ? nil : s)
    }

    /// nil unless "YYYY-MM-DD_HHMMSS" or "YYYY-MM-DD_HHMMSS_<one or more characters>",
    /// ASCII digits, month 1-12, day 1-31, hour 0-23, minute 0-59, second 0-59.
    public init?(parsing name: String) {
        let s = Array(name.unicodeScalars)
        guard s.count >= 17 else { return nil }
        func digits(_ range: Range<Int>) -> Int? {
            var v = 0
            for i in range {
                guard s[i].value >= 0x30, s[i].value <= 0x39 else { return nil }
                v = v * 10 + Int(s[i].value - 0x30)
            }
            return v
        }
        guard s[4] == "-", s[7] == "-", s[10] == "_",
              let y = digits(0..<4), let mo = digits(5..<7), let d = digits(8..<10),
              let h = digits(11..<13), let mi = digits(13..<15), let se = digits(15..<17),
              (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, se < 60
        else { return nil }
        var slug: String?
        if s.count > 17 {
            guard s[17] == "_", s.count > 18 else { return nil }
            var view = String.UnicodeScalarView()
            view.append(contentsOf: s[18...])
            slug = String(view)
        }
        self.init(year: y, month: mo, day: d, hour: h, minute: mi, second: se, slug: slug)
    }

    private static func pad(_ n: Int, _ width: Int) -> String {
        let s = String(n)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }

    /// "2026-11-28_090000"
    public var stamp: String {
        "\(Self.pad(year, 4))-\(Self.pad(month, 2))-\(Self.pad(day, 2))_\(Self.pad(hour, 2))\(Self.pad(minute, 2))\(Self.pad(second, 2))"
    }

    public var description: String { slug.map { stamp + "_" + $0 } ?? stamp }

    /// The wall-clock time in `timeZone`; nil if the parts make no date.
    public func date(in timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        c.hour = hour; c.minute = minute; c.second = second
        guard let date = calendar.date(from: c) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard back.year == year, back.month == month, back.day == day,
              back.hour == hour, back.minute == minute, back.second == second else { return nil }
        return date
    }

    /// The same stamp with a suffix for a taken name: "<slug>-<n>", or "<n>" when no slug.
    public func withCollisionSuffix(_ n: Int) -> MeetingFolderName {
        MeetingFolderName(year: year, month: month, day: day, hour: hour, minute: minute,
                          second: second, slug: slug.map { "\($0)-\(n)" } ?? String(n))
    }
}
