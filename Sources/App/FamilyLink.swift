import Foundation

// The shared file the family apps (FIGHT, LIFT, FEAST) read and write in their common App Group.
// Each app owns one entry and only rewrites its own. The format matches LIFT's
// Sources/LiftKit/FamilyLink.swift and FEAST's Sources/FeastKit/FamilyLink.swift; keep all three in step.
// FIGHT rewrites the whole file through these structs, so every field must be here, even ones FIGHT doesn't use. Apple Health stays the fallback when the group isn't available.

struct FamilyFile: Codable, Hashable {
    var version = 1
    var apps: [String: FamilyEntry] = [:]
}

struct FamilyEntry: Codable, Hashable {
    var app: String
    var updated: Date
    /// 0–100, the readiness both apps share.
    var readiness: Int?
    var check: FamilyCheck?
    var fightDate: Date?
    /// The last few weeks of sessions, newest last.
    var sessions: [FamilySession] = []
    /// The latest weigh-in typed into this app (kg) and when it was taken. Readings imported from
    /// Apple Health or from the other app are never sent, so nothing echoes back and forth.
    var bodyWeight: Double?
    var bodyWeightDate: Date?
    /// Sessions planned for the next 7 days (LIFT's plan). FEAST reads it; FIGHT only carries it.
    var upcoming: [FamilyPlannedSession]?
}

/// A session that hasn't happened yet.
struct FamilyPlannedSession: Codable, Hashable {
    enum Intensity: String, Codable { case easy, moderate, hard }
    var date: Date
    var minutes: Double
    var kind: FamilySession.Kind
    var intensity: Intensity
}

struct FamilyCheck: Codable, Hashable {
    var date: Date
    var sleepHours: Double?
    var soreness: Int?
    var legsSore: Bool?
    var restingHR: Int?
    var hrv: Double?
}

struct FamilySession: Codable, Hashable {
    enum Kind: String, Codable { case gym, kickboxing, sparring }
    var date: Date
    var minutes: Double
    var kind: Kind
    var rpe: Double
    var averageHR: Int?
    /// Legs were trained hard (gym leg day, sparring).
    var legs: Bool
    /// Training load in the shared TRIMP / session-RPE units, when the app worked it out.
    var load: Double?
    /// Hard by the sending app's own rule (it has the full data); the other app uses it as sent.
    var hard: Bool?
}

/// A LIFT gym session, counted in FIGHT's training load.
struct GymLoad: Codable, Hashable {
    var date: Date
    var minutes: Double
    var load: Double
    /// Heavy leg day or a very hard session: counts as "hard" for readiness.
    var hard: Bool
    var legs: Bool
}

enum FamilyLink {
    static let groupID = "group.com.shon.family"
    static let fileName = "family.json"
    static let lift = "lift"
    static let fight = "fight"
    static let feast = "feast"

    // MARK: Reading LIFT

    /// LIFT's gym sessions as training load.
    static func gymLoads(_ entry: FamilyEntry?) -> [GymLoad] {
        guard let entry else { return [] }
        return entry.sessions.filter { $0.kind == .gym }.map { s in
            let load = s.load ?? s.rpe * s.minutes * 0.25
            return GymLoad(date: s.date, minutes: s.minutes, load: load,
                           hard: s.hard ?? (s.rpe >= 8), legs: s.legs)
        }
    }

    /// Shared-file sessions first; Apple Health only fills in what the file doesn't have.
    static func merge(family: [GymLoad], health: [GymLoad]) -> [GymLoad] {
        let extra = health.filter { h in !family.contains { abs($0.date.timeIntervalSince(h.date)) < 600 } }
        return (family + extra).sorted { $0.date < $1.date }
    }

    /// LIFT's morning check as a FIGHT readiness reading, if it's from today and FIGHT has none.
    static func importedReading(_ entry: FamilyEntry?, existing: [ReadinessReading], now: Date = Date(),
                                calendar: Calendar = .current) -> ReadinessReading? {
        guard let c = entry?.check, let rhr = c.restingHR, calendar.isDate(c.date, inSameDayAs: now),
              !existing.contains(where: { calendar.isDate($0.date, inSameDayAs: c.date) }) else { return nil }
        return ReadinessReading(date: c.date, durationSeconds: 60, restingHR: rhr, rmssd: c.hrv, artifactRate: nil,
                                sleepQuality: 3, soreness: c.soreness ?? 2, source: "lift", sleepHours: c.sleepHours)
    }

    /// The latest weigh-in typed into LIFT or FEAST (`app`), for a day this fighter has none yet.
    static func importedWeighIn(_ entry: FamilyEntry?, existing: [WeighIn], profileID: UUID, app: String = lift,
                                calendar: Calendar = .current) -> WeighIn? {
        guard let kg = entry?.bodyWeight, let date = entry?.bodyWeightDate, kg >= 30, kg <= 250,
              !existing.contains(where: { $0.profileID == profileID && calendar.isDate($0.date, inSameDayAs: date) })
        else { return nil }
        return WeighIn(profileID: profileID, date: date, weightKg: kg, notes: "From \(app.uppercased())", source: app)
    }

    // MARK: Writing FIGHT

    /// FIGHT's own entry: the last 28 days of sessions, the latest check, readiness and fight date.
    static func entry(profile: AthleteProfile, workouts: [SavedWorkout], readings: [ReadinessReading],
                      weighIns: [WeighIn] = [], readiness: Int?, now: Date = Date()) -> FamilyEntry {
        let from = now.addingTimeInterval(-28 * 86_400)
        let sessions = workouts
            .filter { $0.profileID == profile.id && $0.startDate >= from }
            .sorted { $0.startDate < $1.startDate }
            .map { w -> FamilySession in
                let sparring = w.category == .sparring || w.drillTag == .hardSparring || w.drillTag == .sharkTank
                return FamilySession(date: w.startDate, minutes: w.duration / 60, kind: sparring ? .sparring : .kickboxing,
                                     rpe: Double(w.rpe), averageHR: w.averageBPM > 0 ? w.averageBPM : nil,
                                     legs: sparring, load: w.effectiveLoad,
                                     hard: CoachEngine.isHardSession(w, profile: profile))
            }
        let latest = readings
            .filter { $0.source != "lift" && now.timeIntervalSince($0.date) < 18 * 3600 }
            .max { $0.date < $1.date }
        let check = latest.map {
            FamilyCheck(date: $0.date, sleepHours: $0.sleepHours, soreness: $0.hasSelfRatings ? $0.soreness : nil,
                        legsSore: nil, restingHR: $0.restingHR, hrv: $0.rmssd)
        }
        let own = weighIns.filter { $0.profileID == profile.id && $0.isOwn && $0.date <= now }.max { $0.date < $1.date }
        return FamilyEntry(app: fight, updated: now, readiness: readiness, check: check,
                           fightDate: profile.fightDate, sessions: sessions,
                           bodyWeight: own?.weightKg, bodyWeightDate: own?.date)
    }

    /// Replaces our entry and keeps everyone else's.
    static func merged(_ file: FamilyFile?, with entry: FamilyEntry) -> FamilyFile {
        var f = file ?? FamilyFile()
        f.apps[entry.app] = entry
        return f
    }
}

/// Reads and writes the family file. `fileURL` is nil when the build isn't signed with the App Group.
enum FamilyLinkIO {
    static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FamilyLink.groupID)?
            .appendingPathComponent(FamilyLink.fileName)
    }

    static var isAvailable: Bool { fileURL != nil }

    static func read() -> FamilyFile? {
        guard let url = fileURL else { return nil }
        var out: FamilyFile?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { u in
            guard let data = try? Data(contentsOf: u) else { return }
            out = try? decoder.decode(FamilyFile.self, from: data)
        }
        return out
    }

    static func write(_ entry: FamilyEntry) {
        guard let url = fileURL else { return }
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: nil) { u in
            let current = (try? Data(contentsOf: u)).flatMap { try? decoder.decode(FamilyFile.self, from: $0) }
            if let data = try? encoder.encode(FamilyLink.merged(current, with: entry)) {
                try? data.write(to: u, options: .atomic)
            }
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
