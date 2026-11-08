import Foundation

// Routines are schedules (`/api/schedules`), as on desktop (`Schedule` in
// desktop's shared types).

public enum ScheduleSpec: Codable, Sendable, Hashable {
    case once(runAt: Date)
    case cron(String)
    case rrule(String)

    private enum Keys: String, CodingKey { case type, runAt, expression, rrule }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "once": self = .once(runAt: try c.decode(Date.self, forKey: .runAt))
        case "rrule": self = .rrule(try c.decode(String.self, forKey: .rrule))
        default: self = .cron(try c.decodeIfPresent(String.self, forKey: .expression) ?? "")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .once(let date):
            try c.encode("once", forKey: .type)
            try c.encode(date, forKey: .runAt)
        case .cron(let expression):
            try c.encode("cron", forKey: .type)
            try c.encode(expression, forKey: .expression)
        case .rrule(let rule):
            try c.encode("rrule", forKey: .type)
            try c.encode(rule, forKey: .rrule)
        }
    }

    /// "Weekdays at 8:00 AM", "Fridays at 4:00 PM", "Once, Thu 10:00 AM".
    public var label: String {
        switch self {
        case .once(let date):
            return "Once, " + date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        case .rrule(let rule):
            return Self.describe(rrule: rule) ?? "Repeats"
        case .cron(let expression):
            return Self.describe(cron: expression) ?? expression
        }
    }

    /// FREQ=DAILY|WEEKLY|MONTHLY with BYDAY / BYHOUR / BYMINUTE.
    static func describe(rrule: String) -> String? {
        var fields: [String: String] = [:]
        for part in rrule.replacingOccurrences(of: "RRULE:", with: "").split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 { fields[pair[0].uppercased()] = pair[1].uppercased() }
        }
        guard let freq = fields["FREQ"] else { return nil }
        var time = ""
        if let hour = fields["BYHOUR"].flatMap({ Int($0.split(separator: ",").first ?? "") }) {
            var components = DateComponents()
            components.hour = hour
            components.minute = fields["BYMINUTE"].flatMap { Int($0.split(separator: ",").first ?? "") } ?? 0
            if let date = Calendar.current.date(from: components) {
                time = " at " + date.formatted(date: .omitted, time: .shortened)
            }
        }
        let dayNames = ["MO": "Mondays", "TU": "Tuesdays", "WE": "Wednesdays", "TH": "Thursdays", "FR": "Fridays", "SA": "Saturdays", "SU": "Sundays"]
        switch freq {
        case "DAILY": return "Every day" + time
        case "WEEKLY":
            let days = (fields["BYDAY"] ?? "").split(separator: ",").map(String.init)
            if Set(days) == ["MO", "TU", "WE", "TH", "FR"] { return "Weekdays" + time }
            let names = days.compactMap { dayNames[$0] }
            return (names.isEmpty ? "Every week" : ListFormatter.localizedString(byJoining: names)) + time
        case "MONTHLY": return "Every month" + time
        case "HOURLY": return "Every hour"
        default: return nil
        }
    }

    static func describe(cron: String) -> String? {
        let parts = cron.split(separator: " ").map(String.init)
        guard parts.count == 5, let minute = Int(parts[0]), let hour = Int(parts[1]),
              parts[2] == "*", parts[3] == "*" else { return nil }
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let time = Calendar.current.date(from: components)?.formatted(date: .omitted, time: .shortened) ?? "\(hour):\(minute)"
        let names = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]
        let days: String
        switch parts[4] {
        case "*": days = "Every day"
        case "1-5": days = "Weekdays"
        case "0,6", "6,0": days = "Weekends"
        default:
            let list = parts[4].split(separator: ",").compactMap { Int($0) }.filter { (0...6).contains($0) }.map { names[$0] }
            guard !list.isEmpty else { return nil }
            days = ListFormatter.localizedString(byJoining: list)
        }
        return "\(days) at \(time)"
    }
}

public struct ScheduleRun: Codable, Sendable, Hashable, Identifiable {
    public struct Output: Codable, Sendable, Hashable {
        public let report: String?
        public let conversationId: String?
    }

    public let id: String
    public let scheduleId: String
    public let scheduledFor: Date?
    /// pending, running, completed, failed, partial.
    public let status: String
    public let startedAt: Date?
    public let completedAt: Date?
    public let output: Output?
    public let error: String?
}

public struct Schedule: Codable, Sendable, Hashable, Identifiable {
    public struct Context: Codable, Sendable, Hashable {
        public let routineId: String?
    }

    public let id: String
    /// ONE_SHOT or RECURRING.
    public let kind: String
    public let name: String
    public let prompt: String
    /// active, paused, completed, failed.
    public var status: String
    public let timezone: String?
    public let scheduleSpec: ScheduleSpec
    public let nextRunAt: Date?
    public let lastRunAt: Date?
    public let lastRun: ScheduleRun?
    public let context: Context?

    public var isPaused: Bool { status == "paused" }
}

/// A routine from desktop's gallery (`schedules/lib/routines.ts`).
public struct RoutineTemplate: Identifiable, Sendable, Hashable {
    public enum Category: String, Sendable, CaseIterable {
        case meetings, rhythm, personal

        public var label: String {
            switch self {
            case .meetings: return "From meetings"
            case .rhythm: return "Weekly rhythm"
            case .personal: return "Personal"
            }
        }
    }

    public enum Spec: Sendable, Hashable {
        case cron(String)
        /// Three days from now at 10:00 (desktop's buildFollowUpRunAt).
        case followUp

        func build(now: Date = .now) -> ScheduleSpec {
            switch self {
            case .cron(let expression): return .cron(expression)
            case .followUp:
                let calendar = Calendar.current
                var run = calendar.date(byAdding: .day, value: 3, to: now) ?? now
                run = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: run) ?? run
                if run <= now { run = calendar.date(byAdding: .day, value: 1, to: run) ?? run }
                return .once(runAt: run)
            }
        }
    }

    public let id: String
    public let name: String
    public let summary: String
    public let job: String
    public let category: Category
    public let recurring: Bool
    public let featured: Bool
    public let spec: Spec
    public let prompt: String
}
