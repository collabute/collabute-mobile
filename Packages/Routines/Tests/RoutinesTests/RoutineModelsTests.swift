import Foundation
import Testing
@testable import Routines

@Suite struct ScheduleSpecTests {
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    @Test func decodesEveryKindTheGatewaySends() throws {
        let once = try decoder.decode(ScheduleSpec.self, from: Data(#"{"type":"once","runAt":"2026-11-20T06:00:00Z"}"#.utf8))
        #expect(once == .once(runAt: Date(timeIntervalSince1970: 1_795_154_400)))
        let cron = try decoder.decode(ScheduleSpec.self, from: Data(#"{"type":"cron","expression":"0 8 * * 1-5"}"#.utf8))
        #expect(cron == .cron("0 8 * * 1-5"))
        let rrule = try decoder.decode(ScheduleSpec.self, from: Data(#"{"type":"rrule","rrule":"FREQ=DAILY"}"#.utf8))
        #expect(rrule == .rrule("FREQ=DAILY"))
    }

    @Test func roundTripsThroughTheCreateBody() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        for spec in [ScheduleSpec.cron("0 16 * * 5"), .rrule("FREQ=WEEKLY;BYDAY=MO"), .once(runAt: Date(timeIntervalSince1970: 1_800_000_000))] {
            #expect(try decoder.decode(ScheduleSpec.self, from: encoder.encode(spec)) == spec)
        }
    }

    @Test func describesCron() {
        #expect(ScheduleSpec.describe(cron: "0 8 * * 1-5")?.hasPrefix("Weekdays at ") == true)
        #expect(ScheduleSpec.describe(cron: "0 10 * * 2,4")?.hasPrefix("Tuesdays and Thursdays at ") == true)
        #expect(ScheduleSpec.describe(cron: "30 9 * * *")?.hasPrefix("Every day at ") == true)
        #expect(ScheduleSpec.describe(cron: "0 9 1 * *") == nil)
        #expect(ScheduleSpec.describe(cron: "garbage") == nil)
        #expect(ScheduleSpec.describe(cron: "0 9 * * 9") == nil)
    }

    @Test func describesRRule() {
        #expect(ScheduleSpec.describe(rrule: "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=8")?.hasPrefix("Weekdays at ") == true)
        #expect(ScheduleSpec.describe(rrule: "FREQ=DAILY") == "Every day")
        #expect(ScheduleSpec.describe(rrule: "FREQ=YEARLY") == nil)
        #expect(ScheduleSpec.describe(rrule: "") == nil)
    }

    @Test func followUpRunsThreeDaysOutAtTen() throws {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        guard case .once(let runAt) = RoutineTemplate.Spec.followUp.build(now: now) else {
            Issue.record("expected a one-shot")
            return
        }
        let calendar = Calendar.current
        #expect(calendar.component(.hour, from: runAt) == 10)
        #expect(calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: runAt)).day == 3)
        #expect(runAt > now)
    }

    @Test func galleryTemplatesAreUniqueAndValid() {
        let ids = RoutineTemplate.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for template in RoutineTemplate.all {
            if case .cron(let expression) = template.spec {
                #expect(ScheduleSpec.describe(cron: expression) != nil, "\(template.id)")
            }
        }
    }
}
