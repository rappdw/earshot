import Foundation

public enum MeetingTime {
    private struct Parts {
        var year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int
        var offset: Int
    }

    private static func parts(_ date: Date, timeZone: TimeZone) -> Parts {
        let whole = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: whole)
        return Parts(year: c.year ?? 0, month: c.month ?? 0, day: c.day ?? 0,
                     hour: c.hour ?? 0, minute: c.minute ?? 0, second: c.second ?? 0,
                     offset: timeZone.secondsFromGMT(for: whole))
    }

    private static func pad(_ n: Int, _ width: Int) -> String {
        let s = String(n)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }

    private static func offsetText(_ seconds: Int, colon: Bool, withSeconds: Bool) -> String {
        let magnitude = abs(seconds)
        let h = magnitude / 3600, m = (magnitude % 3600) / 60, s = magnitude % 60
        var out = (seconds < 0 ? "-" : "+") + pad(h, 2) + (colon ? ":" : "") + pad(m, 2)
        if withSeconds, s != 0 { out += ":" + pad(s, 2) }
        return out
    }

    /// "2026-11-28_090000": date +%Y-%m-%d_%H%M%S.
    public static func folderStamp(_ date: Date, timeZone: TimeZone) -> String {
        let p = parts(date, timeZone: timeZone)
        return "\(pad(p.year, 4))-\(pad(p.month, 2))-\(pad(p.day, 2))_\(pad(p.hour, 2))\(pad(p.minute, 2))\(pad(p.second, 2))"
    }

    private static func wallClock(_ p: Parts) -> String {
        "\(pad(p.year, 4))-\(pad(p.month, 2))-\(pad(p.day, 2))T\(pad(p.hour, 2)):\(pad(p.minute, 2)):\(pad(p.second, 2))"
    }

    /// "2026-11-28T09:00:00+0100": date +%Y-%m-%dT%H:%M:%S%z (meeting.json).
    public static func cliTimestamp(_ date: Date, timeZone: TimeZone) -> String {
        let p = parts(date, timeZone: timeZone)
        return wallClock(p) + offsetText(p.offset, colon: false, withSeconds: false)
    }

    /// "2026-11-28T09:00:00+01:00": datetime.now().astimezone().isoformat(timespec="seconds").
    /// UTC gives "+00:00", never "Z".
    public static func isoSeconds(_ date: Date, timeZone: TimeZone) -> String {
        let p = parts(date, timeZone: timeZone)
        return wallClock(p) + offsetText(p.offset, colon: true, withSeconds: true)
    }

    /// Parses either offset form (+0100 or +01:00), or "Z". A fraction of a
    /// second is allowed. nil when unreadable.
    public static func parse(_ text: String) -> Date? {
        let b = Array(text.utf8)
        var i = 0
        func number(_ count: Int) -> Int? {
            guard i + count <= b.count else { return nil }
            var v = 0
            for k in 0..<count {
                let c = b[i + k]
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int(c - 0x30)
            }
            i += count
            return v
        }
        func literal(_ c: UInt8) -> Bool {
            guard i < b.count, b[i] == c else { return false }
            i += 1
            return true
        }
        guard let year = number(4), literal(0x2D), let month = number(2), literal(0x2D),
              let day = number(2), literal(0x54), let hour = number(2), literal(0x3A),
              let minute = number(2), literal(0x3A), let second = number(2) else { return nil }
        var fraction = 0.0
        if literal(0x2E) {
            var scale = 0.1
            var digits = 0
            while i < b.count, b[i] >= 0x30, b[i] <= 0x39 {
                fraction += Double(b[i] - 0x30) * scale
                scale /= 10
                i += 1
                digits += 1
            }
            if digits == 0 { return nil }
        }
        var offset = 0
        if literal(0x5A) {
            offset = 0
        } else if i < b.count, b[i] == 0x2B || b[i] == 0x2D {
            let sign = b[i] == 0x2D ? -1 : 1
            i += 1
            guard let oh = number(2) else { return nil }
            _ = literal(0x3A)
            guard let om = number(2), oh < 24, om < 60 else { return nil }
            offset = sign * (oh * 3600 + om * 60)
        } else {
            return nil
        }
        guard i == b.count, (1...12).contains(month), (1...31).contains(day),
              hour < 24, minute < 60, second < 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        c.hour = hour; c.minute = minute; c.second = second
        guard let utc = calendar.date(from: c) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: utc)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return Date(timeIntervalSince1970: utc.timeIntervalSince1970 - Double(offset) + fraction)
    }
}
