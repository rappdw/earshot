import Foundation

public enum MeetingMode: Sendable, Equatable {
    case call, inPerson
    /// A transcribed link: no recording, no audio (DESIGN 4.17).
    case link
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "call": self = .call
        case "in-person": self = .inPerson
        case "link": self = .link
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .call: return "call"
        case .inPerson: return "in-person"
        case .link: return "link"
        case .other(let s): return s
        }
    }
}

/// meeting.json: typed access over the file's JSON object. Every field the
/// file had, known or not, stays in place on a rewrite.
public struct MeetingRecord: Sendable, Equatable {
    public struct Files: Sendable, Equatable {
        public var farRemote: String
        public var nearMe: String?
        public var monitorStereo: String?

        public init(farRemote: String, nearMe: String? = nil, monitorStereo: String? = nil) {
            self.farRemote = farRemote
            self.nearMe = nearMe
            self.monitorStereo = monitorStereo
        }
    }

    public private(set) var json: JSONObject

    public init(json: JSONObject) { self.json = json }

    /// Parses meeting.json bytes; throws JSONParseError, or
    /// MeetingFolderError.unreadable when the top level is not an object.
    public init(data: Data) throws {
        guard case .object(let object) = try JSONText.parse(data) else {
            throw MeetingFolderError.unreadable(file: MeetingFolder.recordFileName,
                                                reason: "the top level is not an object")
        }
        self.json = object
    }

    /// pythonDump(json, indent: 2) + "\n", as UTF-8.
    public func encoded() -> Data {
        Data((JSONText.pythonDump(.object(json), indent: 2) + "\n").utf8)
    }

    private static func withoutControls(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where scalar.value >= 0x20 { out.append(scalar) }
        return String(out)
    }

    /// The CLI's fields in the CLI's order (DESIGN 4.2). Nil values are written as null.
    /// The title has U+0000-U+001F removed, as json_escape does; nil gives "".
    /// far_channels and near_channels are written as strings ("1").
    public static func newRecording(title: String?, mode: MeetingMode, profile: String,
                                    farDevice: String, nearDevice: String?,
                                    sampleRate: Int, farChannels: Int, nearChannels: Int?,
                                    startedAt: Date, endedAt: Date?, durationSeconds: Int?,
                                    stopReason: String?, files: Files,
                                    timeZone: TimeZone,
                                    context: MeetingContext? = nil) -> MeetingRecord {
        var filesObject = JSONObject()
        filesObject["far_remote"] = .string(files.farRemote)
        filesObject["near_me"] = .optional(files.nearMe)
        filesObject["monitor_stereo"] = .optional(files.monitorStereo)
        var o = JSONObject()
        o["title"] = .string(withoutControls(title ?? ""))
        o["profile"] = .string(profile)
        o["mode"] = .string(mode.rawValue)
        o["far_device"] = .string(farDevice)
        o["near_device"] = .optional(nearDevice)
        o["sample_rate"] = .int(sampleRate)
        o["far_channels"] = .string(String(farChannels))
        o["near_channels"] = .optional(nearChannels.map { String($0) })
        o["started_at"] = .string(MeetingTime.cliTimestamp(startedAt, timeZone: timeZone))
        o["ended_at"] = .optional(endedAt.map { MeetingTime.cliTimestamp($0, timeZone: timeZone) })
        o["duration_sec"] = .optional(durationSeconds)
        o["stop_reason"] = .optional(stopReason)
        o["files"] = .object(filesObject)
        if let context { o[contextKey] = .string(context.rawValue) }
        return MeetingRecord(json: o)
    }

    /// "context"
    public static let contextKey = "context"
    /// "source_url": the link a link item was made from.
    public static let sourceURLKey = "source_url"
    /// "source": earmark's name for the kind of link (checked, see LinkMeeting.safeSource).
    public static let sourceKey = "source"

    /// mode is exactly "link".
    public var isLink: Bool { modeText == "link" }

    /// source_url when isLink and it is a string; else nil.
    public var sourceURL: String? { isLink ? string(Self.sourceURLKey) : nil }

    /// A link item (DESIGN 4.17): the CLI's fields in the CLI's order, those that
    /// do not apply as null, then context (when given), source_url and source.
    /// started_at is when the link was added, ended_at when the meeting was made.
    public static func newLink(title: String, link: LinkAddress, source: String?, context: MeetingContext?,
                               addedAt: Date, madeAt: Date, durationSeconds: Double?,
                               timeZone: TimeZone) -> MeetingRecord {
        var filesObject = JSONObject()
        filesObject["far_remote"] = .null
        filesObject["near_me"] = .null
        filesObject["monitor_stereo"] = .null
        var whole: Int?
        if let durationSeconds, durationSeconds.isFinite, durationSeconds >= 0, durationSeconds < 1e15 {
            whole = Int(durationSeconds.rounded(.down))
        }
        var o = JSONObject()
        o["title"] = .string(withoutControls(title))
        o["profile"] = .string("iphone")
        o["mode"] = .string(MeetingMode.link.rawValue)
        o["far_device"] = .null
        o["near_device"] = .null
        o["sample_rate"] = .null
        o["far_channels"] = .null
        o["near_channels"] = .null
        o["started_at"] = .string(MeetingTime.cliTimestamp(addedAt, timeZone: timeZone))
        o["ended_at"] = .string(MeetingTime.cliTimestamp(madeAt, timeZone: timeZone))
        o["duration_sec"] = .optional(whole)
        o["stop_reason"] = .null
        o["files"] = .object(filesObject)
        if let context { o[contextKey] = .string(context.rawValue) }
        o[sourceURLKey] = .string(link.text)
        o[sourceKey] = .optional(source)
        return MeetingRecord(json: o)
    }

    /// .business or .personal when "context" is exactly "business" or
    /// "personal"; nil otherwise.
    public var context: MeetingContext? {
        guard let text = string(Self.contextKey) else { return nil }
        return MeetingContext(rawValue: text)
    }

    // MARK: Typed reads

    private func string(_ key: String) -> String? { json[key]?.stringValue }

    public var title: String? { string("title") }
    public var modeText: String? { string("mode") }

    /// meetings.py: missing or empty mode means a call.
    public var mode: MeetingMode {
        guard let text = modeText, !text.isEmpty else { return .call }
        return MeetingMode(rawValue: text)
    }

    /// transcribe.py: only the exact text "in-person".
    public var isInPerson: Bool { modeText == "in-person" }

    public var profile: String? { string("profile") }
    public var farDevice: String? { string("far_device") }
    public var nearDevice: String? { string("near_device") }
    public var sampleRate: Int? { json["sample_rate"]?.numberValue?.intValue }

    private func channelText(_ key: String) -> String? {
        switch json[key] {
        case .string(let s)?: return s
        case .number(let n)?: return n.text
        default: return nil
        }
    }

    public var farChannels: String? { channelText("far_channels") }
    public var nearChannels: String? { channelText("near_channels") }
    public var startedAtText: String? { string("started_at") }
    public var startedAt: Date? { startedAtText.flatMap(MeetingTime.parse) }
    public var endedAtText: String? { string("ended_at") }
    public var endedAt: Date? { endedAtText.flatMap(MeetingTime.parse) }
    public var durationSeconds: Double? { json["duration_sec"]?.numberValue?.doubleValue }
    public var stopReason: String? { string("stop_reason") }

    /// nil unless "files" is an object with a string far_remote.
    public var files: Files? {
        guard let object = json["files"]?.objectValue,
              let far = object["far_remote"]?.stringValue else { return nil }
        return Files(farRemote: far, nearMe: object["near_me"]?.stringValue,
                     monitorStereo: object["monitor_stereo"]?.stringValue)
    }

    // MARK: Writes (a key keeps its position; a new key goes at the end)

    public mutating func setTitle(_ title: String) {
        json["title"] = .string(Self.withoutControls(title))
    }

    public mutating func setEnded(at date: Date, durationSeconds: Int, stopReason: String,
                                  timeZone: TimeZone) {
        json["ended_at"] = .string(MeetingTime.cliTimestamp(date, timeZone: timeZone))
        json["duration_sec"] = .int(durationSeconds)
        json["stop_reason"] = .string(stopReason)
    }

    /// "context" = context.rawValue, in place when present, else appended last;
    /// nil removes the key. Every other field stays where it was.
    public mutating func setContext(_ context: MeetingContext?) {
        json[Self.contextKey] = context.map { .string($0.rawValue) }
    }

    /// files = {"far_remote", "near_me", "monitor_stereo"} in that order (nil as null);
    /// the "files" key keeps its position.
    public mutating func setFiles(_ files: Files) {
        var object = JSONObject()
        object["far_remote"] = .string(files.farRemote)
        object["near_me"] = .optional(files.nearMe)
        object["monitor_stereo"] = .optional(files.monitorStereo)
        json["files"] = .object(object)
    }

    /// "near_device_at_start"
    public static let nearDeviceAtStartKey = "near_device_at_start"
    /// "near_switch_sec"
    public static let nearSwitchSecondsKey = "near_switch_sec"

    /// near_device = name (in place); near_device_at_start = previous (appended,
    /// only if absent); near_switch_sec = atSeconds (appended). Nothing else moves.
    public mutating func setNearSwitch(to name: String, from previous: String, atSeconds: Int) {
        json["near_device"] = .string(name)
        if json[Self.nearDeviceAtStartKey] == nil { json[Self.nearDeviceAtStartKey] = .string(previous) }
        json[Self.nearSwitchSecondsKey] = .int(atSeconds)
    }

    public var nearDeviceAtStart: String? { string(Self.nearDeviceAtStartKey) }
    public var nearSwitchSeconds: Int? { json[Self.nearSwitchSecondsKey]?.numberValue?.intValue }

    public subscript(field key: String) -> JSONValue? {
        get { json[key] }
        set { json[key] = newValue }
    }
}
