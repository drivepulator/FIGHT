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

    // MARK: Review fixes

    func testLiftsHardFlagIsUsedAsSent() {
        var e = liftEntry()
        e.sessions[1].hard = true
        XCTAssertEqual(FamilyLink.gymLoads(e).last?.hard, true, "LIFT's own call wins")
    }

    func testWeighInsAreSharedBothWaysWithoutEchoes() {
        let now = Date()
        var p = AthleteProfile()
        p.weightKg = 70
        let typed = WeighIn(profileID: p.id, date: now.addingTimeInterval(-86400), weightKg: 71)
        let health = WeighIn(profileID: p.id, date: now.addingTimeInterval(-3600), weightKg: 70.5, notes: "Apple Health")
        let fromLift = WeighIn(profileID: p.id, date: now, weightKg: 70.2, notes: "From LIFT", source: "lift")
        let e = FamilyLink.entry(profile: p, workouts: [], readings: [], weighIns: [typed, health, fromLift], readiness: nil)
        XCTAssertEqual(e.bodyWeight, 71, "only a weigh-in typed into FIGHT is sent")
        XCTAssertEqual(e.bodyWeightDate, typed.date)

        var lift = liftEntry(now: now)
        lift.bodyWeight = 69.8
        lift.bodyWeightDate = now.addingTimeInterval(-2 * 86400)
        let w = FamilyLink.importedWeighIn(lift, existing: [typed], profileID: p.id)
        XCTAssertEqual(w?.weightKg, 69.8)
        XCTAssertEqual(w?.date, lift.bodyWeightDate, "kept at the time it was taken")
        XCTAssertEqual(w?.isOwn, false)
        lift.bodyWeightDate = typed.date.addingTimeInterval(600)
        XCTAssertNil(FamilyLink.importedWeighIn(lift, existing: [typed], profileID: p.id), "that day already has one")
        lift.bodyWeightDate = nil
        XCTAssertNil(FamilyLink.importedWeighIn(lift, existing: [], profileID: p.id), "undated weights are ignored")
    }

    func testCampCountsLiftsGymWork() throws {
        var p = AthleteProfile()
        p.campLengthWeeks = 8
        p.fightDate = Date().addingTimeInterval(50 * 86400)     // camp started about 6 days ago
        let before = (10...30).map { GymLoad(date: Date().addingTimeInterval(-Double($0) * 86400), minutes: 60, load: 300, hard: true, legs: false) }
        let thisWeek = [GymLoad(date: Date().addingTimeInterval(-3600), minutes: 60, load: 70, hard: false, legs: false)]
        let without = try XCTUnwrap(CampPlanner.buildPlan(profile: p, workouts: []))
        let with = try XCTUnwrap(CampPlanner.buildPlan(profile: p, workouts: [], gym: before + thisWeek))
        XCTAssertGreaterThan(with.baselineWeeklyLoad, without.baselineWeeklyLoad, "gym fitness counts at camp start")
        let week = try XCTUnwrap(with.weeks.first { $0.index == with.currentWeekIndex })
        XCTAssertEqual(week.actualSessions, 1)
        XCTAssertEqual(week.actualLoad, 70, accuracy: 0.001)
    }

    func testOneLowMorningOnlyCountsThroughTheWeek() {
        let now = Date()
        func reading(_ daysAgo: Double, _ rmssd: Double) -> ReadinessReading {
            var r = ReadinessReading(durationSeconds: 120, restingHR: 55, rmssd: rmssd, artifactRate: 0, sleepQuality: 4, soreness: 2)
            r.date = now.addingTimeInterval(-daysAgo * 86400)
            return r
        }
        let history = (1...20).map { reading(Double($0), $0 % 2 == 0 ? 70 : 90) }
        let low = reading(0, 50)
        let z = CoachEngine.hrvSignal(today: low, readings: [low] + history, now: now) ?? -99
        XCTAssertGreaterThan(z, -1, "LIFT gives the same morning the same answer")
    }
}

/// FEAST joins the family file: its weigh-ins come in, and LIFT's planned week survives FIGHT's rewrite.
final class FamilyFeastTests: XCTestCase {
    func testFeastWeighIn() {
        let p = AthleteProfile()
        let feast = FamilyEntry(app: FamilyLink.feast, updated: Date(), bodyWeight: 70.4, bodyWeightDate: Date())
        let w = FamilyLink.importedWeighIn(feast, existing: [], profileID: p.id, app: FamilyLink.feast)
        XCTAssertEqual(w?.weightKg, 70.4)
        XCTAssertEqual(w?.source, "feast")
        XCTAssertEqual(w?.notes, "From FEAST")
        XCTAssertEqual(w?.isOwn, false)
    }

    func testUpcomingSurvivesRewrite() throws {
        var lift = FamilyEntry(app: FamilyLink.lift, updated: Date(timeIntervalSince1970: 1_000))
        lift.upcoming = [FamilyPlannedSession(date: Date(timeIntervalSince1970: 2_000), minutes: 60, kind: .gym, intensity: .moderate)]
        let start = FamilyLink.merged(nil, with: lift)
        let rewritten = FamilyLink.merged(start, with: FamilyEntry(app: FamilyLink.fight, updated: Date(timeIntervalSince1970: 3_000)))
        let back = try JSONDecoder().decode(FamilyFile.self, from: JSONEncoder().encode(rewritten))
        XCTAssertEqual(back.apps[FamilyLink.lift]?.upcoming, lift.upcoming)
        let old = #"{"version":1,"apps":{"lift":{"app":"lift","updated":0,"sessions":[]}}}"#
        XCTAssertNil(try JSONDecoder().decode(FamilyFile.self, from: Data(old.utf8)).apps["lift"]?.upcoming)
    }
}
