import XCTest

final class FamilyLinkTests: XCTestCase {
    private func liftEntry(now: Date = Date()) -> FamilyEntry {
        FamilyEntry(app: FamilyLink.lift, updated: now, readiness: 66,
                    check: FamilyCheck(date: now.addingTimeInterval(-600), sleepHours: 7.5, soreness: 2,
                                       legsSore: false, restingHR: 54, hrv: 72),
                    fightDate: nil,
                    sessions: [FamilySession(date: now.addingTimeInterval(-86400), minutes: 60, kind: .gym, rpe: 8,
                                             averageHR: 120, legs: true, load: 80),
                               FamilySession(date: now.addingTimeInterval(-3 * 86400), minutes: 50, kind: .gym, rpe: 6,
                                             averageHR: nil, legs: false, load: nil)])
    }

    func testGymLoadsFromLift() {
        let g = FamilyLink.gymLoads(liftEntry())
        XCTAssertEqual(g.count, 2)
        XCTAssertEqual(g.first?.load, 80)
        XCTAssertTrue(g.first?.hard == true, "a hard leg day counts as hard")
        XCTAssertEqual(g.last?.load ?? 0, 6 * 50 * 0.25, accuracy: 0.001, "falls back to session RPE")
        XCTAssertTrue(FamilyLink.gymLoads(nil).isEmpty)
    }

    func testHealthOnlyFillsGaps() {
        let now = Date()
        let file = [GymLoad(date: now, minutes: 60, load: 80, hard: false, legs: false)]
        let health = [GymLoad(date: now.addingTimeInterval(120), minutes: 60, load: 70, hard: false, legs: false),
                      GymLoad(date: now.addingTimeInterval(-2 * 86400), minutes: 45, load: 60, hard: false, legs: false)]
        let merged = FamilyLink.merge(family: file, health: health)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.last?.load, 80)
    }

    func testGymLoadRaisesFatigue() throws {
        let gym = (1...7).map { GymLoad(date: Date().addingTimeInterval(-Double($0) * 86400), minutes: 60, load: 80, hard: false, legs: false) }
        let without = try XCTUnwrap(CoachEngine.trainingLoad(workouts: []).last)
        let with = try XCTUnwrap(CoachEngine.trainingLoad(workouts: [], gym: gym).last)
        XCTAssertEqual(without.fatigue, 0, accuracy: 0.001)
        XCTAssertGreaterThan(with.fatigue, 30)
    }

    func testImportsTodaysLiftCheckOnce() {
        let now = Date()
        let r = FamilyLink.importedReading(liftEntry(now: now), existing: [], now: now)
        XCTAssertEqual(r?.restingHR, 54)
        XCTAssertEqual(r?.source, "lift")
        XCTAssertEqual(r?.hasSelfRatings, false)
        XCTAssertNil(FamilyLink.importedReading(liftEntry(now: now), existing: [r!], now: now))
    }

    func testFightEntryMarksSparringAndSkipsLiftChecks() {
        var p = AthleteProfile()
        p.fightDate = Date().addingTimeInterval(40 * 86400)
        let reading = ReadinessReading(date: Date(), durationSeconds: 60, restingHR: 52, rmssd: 80, artifactRate: nil,
                                       sleepQuality: 4, soreness: 2, source: "lift")
        let e = FamilyLink.entry(profile: p, workouts: [], readings: [reading], readiness: 70)
        XCTAssertEqual(e.app, FamilyLink.fight)
        XCTAssertEqual(e.fightDate, p.fightDate)
        XCTAssertNil(e.check, "a check imported from LIFT isn't sent back")
        let both = FamilyLink.merged(FamilyLink.merged(nil, with: liftEntry()), with: e)
        XCTAssertEqual(Set(both.apps.keys), [FamilyLink.lift, FamilyLink.fight])
    }
}
