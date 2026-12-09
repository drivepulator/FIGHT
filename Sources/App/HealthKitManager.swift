import Foundation
import HealthKit
import CoreLocation

/// Saves finished FIGHT sessions to Apple Health as workouts,
/// including the full heart-rate trace and active energy.
@MainActor
final class HealthKitManager: ObservableObject {
    @Published private(set) var isAuthorized = false
    @Published var autoSaveEnabled: Bool {
        didSet { UserDefaults.standard.set(autoSaveEnabled, forKey: autoSaveKey) }
    }
    @Published var statusMessage: String = ""
    @Published private(set) var savedWorkoutIDs: Set<UUID> = []

    private let store = HKHealthStore()
    private let autoSaveKey = "fight_healthkit_autosave_v1"
    private let savedIDsKey = "fight_healthkit_saved_ids_v1"
    private let authorizedKey = "fight_healthkit_authorized_v1"

    private let heartRateType = HKQuantityType(.heartRate)
    private let activeEnergyType = HKQuantityType(.activeEnergyBurned)
    private let bpmUnit = HKUnit.count().unitDivided(by: .minute())

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var readTypes: Set<HKObjectType> {
        [HKQuantityType(.restingHeartRate), HKQuantityType(.bodyMass), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]
    }

    // MARK: Reading from Health

    private func quantitySamples(_ type: HKQuantityType, unit: HKUnit, since: Date) async -> [(date: Date, value: Double)] {
        guard isAvailable else { return [] }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil))],
                sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
                limit: 300
            )
            let results = try await descriptor.result(for: store)
            return results.map { ($0.startDate, $0.quantity.doubleValue(for: unit)) }
        } catch {
            statusMessage = "Couldn't read Apple Health: \(error.localizedDescription)"
            return []
        }
    }

    /// Imports body-weight entries (e.g. from a smart scale) as weigh-ins, skipping duplicates.
    @discardableResult
    func importWeighIns(into workoutStore: WorkoutStore, profileID: UUID, days: Int = 60) async -> Int {
        let samples = await quantitySamples(HKQuantityType(.bodyMass), unit: .gramUnit(with: .kilo),
                                            since: Date().addingTimeInterval(-Double(days) * 86400))
        var added = 0
        for s in samples {
            let duplicate = workoutStore.weighIns.contains {
                $0.profileID == profileID && abs($0.date.timeIntervalSince(s.date)) < 4 * 3600
            }
            guard !duplicate, s.value >= 30, s.value <= 250 else { continue }
            workoutStore.addWeighIn(WeighIn(profileID: profileID, date: s.date, weightKg: s.value, notes: "Apple Health", source: "health"))
            added += 1
        }
        statusMessage = added == 0 ? "No new weigh-ins in Apple Health" : "Imported \(added) weigh-in\(added == 1 ? "" : "s") from Apple Health"
        return added
    }

    /// Hours asleep last night (from 6 pm yesterday), from Apple Watch or any sleep app. nil if nothing recorded.
    func lastNightSleepHours() async -> Double? {
        guard isAvailable else { return nil }
        let cal = Calendar.current
        let start = cal.date(bySettingHour: 18, minute: 0, second: 0, of: Date().addingTimeInterval(-86400)) ?? Date().addingTimeInterval(-86400)
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis),
                                             predicate: HKQuery.predicateForSamples(withStart: start, end: Date()))],
                sortDescriptors: [SortDescriptor(\.startDate)],
                limit: 500
            )
            let samples = try await descriptor.result(for: store)
            let asleep: Set<Int> = [HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                                    HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                                    HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                                    HKCategoryValueSleepAnalysis.asleepREM.rawValue]
            // Merge overlapping intervals so two sources aren't double-counted.
            let intervals = samples.filter { asleep.contains($0.value) }
                .map { ($0.startDate, $0.endDate) }
                .sorted { $0.0 < $1.0 }
            var total: TimeInterval = 0
            var current: (Date, Date)?
            for iv in intervals {
                if let c = current, iv.0 <= c.1 {
                    current = (c.0, max(c.1, iv.1))
                } else {
                    if let c = current { total += c.1.timeIntervalSince(c.0) }
                    current = iv
                }
            }
            if let c = current { total += c.1.timeIntervalSince(c.0) }
            return total >= 1800 ? total / 3600 : nil
        } catch {
            return nil
        }
    }

    /// Strength sessions LIFT saved to Apple Health (the fallback when the shared App Group file isn't there).
    func liftSessions(days: Int = 84) async -> [GymLoad] {
        guard isAvailable, isAuthorized else { return [] }
        let since = Date().addingTimeInterval(-Double(days) * 86400)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: since, end: nil),
            HKQuery.predicateForObjects(withMetadataKey: "LiftSession")
        ])
        do {
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.workout(predicate)],
                sortDescriptors: [SortDescriptor(\.startDate, order: .forward)],
                limit: 300
            )
            let workouts = try await descriptor.result(for: store)
            return workouts.map { w in
                let minutes = w.duration / 60
                let rpe = (w.metadata?["LiftRPE"] as? Double) ?? 7
                let session = w.metadata?["LiftSession"] as? String ?? ""
                let legs = ["lower", "lowerB", "fullA", "fullB"].contains(session)
                let load = rpe * minutes * 0.25
                // Same rule LIFT uses (Load.isHard), so both apps call the same sessions hard.
                return GymLoad(date: w.startDate, minutes: minutes, load: load, hard: rpe >= 8 || load >= 90, legs: legs)
            }
        } catch {
            return []
        }
    }

    /// Imports daily resting HR (e.g. from Apple Watch) for days without a readiness check.
    @discardableResult
    func importRestingHR(into workoutStore: WorkoutStore, days: Int = 30) async -> Int {
        let samples = await quantitySamples(HKQuantityType(.restingHeartRate), unit: .count().unitDivided(by: .minute()),
                                            since: Date().addingTimeInterval(-Double(days) * 86400))
        let cal = Calendar.current
        var seenDays = Set(workoutStore.readinessReadings.map { cal.startOfDay(for: $0.date) })
        var added = 0
        for s in samples {
            let day = cal.startOfDay(for: s.date)
            guard !seenDays.contains(day), s.value >= 30, s.value <= 120 else { continue }
            seenDays.insert(day)
            workoutStore.addReadiness(ReadinessReading(
                date: s.date, durationSeconds: 0, restingHR: Int(s.value.rounded()), rmssd: nil, artifactRate: nil,
                sleepQuality: 3, soreness: 2, source: "health"
            ))
            added += 1
        }
        statusMessage = added == 0 ? "No new resting HR in Apple Health" : "Imported \(added) day\(added == 1 ? "" : "s") of resting HR"
        return added
    }

    init() {
        autoSaveEnabled = UserDefaults.standard.object(forKey: autoSaveKey) as? Bool ?? true
        if let stored = UserDefaults.standard.array(forKey: savedIDsKey) as? [String] {
            savedWorkoutIDs = Set(stored.compactMap(UUID.init(uuidString:)))
        }
        refreshAuthorizationState()
    }

    /// HealthKit never reveals read permission, but it does reveal share (write)
    /// permission, which is all this app needs.
    func refreshAuthorizationState() {
        guard isAvailable else {
            isAuthorized = false
            statusMessage = "Apple Health isn't available on this device"
            return
        }
        isAuthorized = store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
            && store.authorizationStatus(for: heartRateType) == .sharingAuthorized
    }

    func requestAuthorization() async {
        guard isAvailable else {
            statusMessage = "Apple Health isn't available on this device"
            return
        }
        let shareTypes: Set<HKSampleType> = [HKObjectType.workoutType(), heartRateType, activeEnergyType,
                                             HKQuantityType(.distanceWalkingRunning), HKSeriesType.workoutRoute()]
        do {
            try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
            UserDefaults.standard.set(true, forKey: authorizedKey)
            refreshAuthorizationState()
            statusMessage = isAuthorized
                ? "Connected to Apple Health"
                : "Health access not granted — enable it in Settings › Health › Data Access & Devices"
        } catch {
            isAuthorized = false
            statusMessage = "Health permission failed: \(error.localizedDescription)"
        }
    }

    func isSaved(_ workout: SavedWorkout) -> Bool {
        savedWorkoutIDs.contains(workout.id)
    }

    private var routeAuthorizationAsked: Bool { UserDefaults.standard.bool(forKey: "fight.health.routeAsked") }

    /// Writes the workout, its heart-rate samples, active calories and (for runs) distance and
    /// route to Health. Returns true on success. Safe to call twice: already-saved workouts are skipped.
    @discardableResult
    func save(workout: SavedWorkout, samples: [HeartRatePoint], sensor: SensorInfo? = nil, route: [RoutePoint] = []) async -> Bool {
        guard isAvailable else { return false }
        guard !savedWorkoutIDs.contains(workout.id) else { return true }
        guard workout.duration >= 60 else {
            statusMessage = "Workouts under 1 minute aren't sent to Apple Health"
            return false
        }

        if !isAuthorized || (workout.run != nil && !routeAuthorizationAsked) {
            // Runs need two more permissions (distance and route); iOS only asks about new ones.
            await requestAuthorization()
            UserDefaults.standard.set(true, forKey: "fight.health.routeAsked")
            guard isAuthorized else { return false }
        }

        let config = HKWorkoutConfiguration()
        config.activityType = Self.activityType(for: workout.category)
        config.locationType = Self.locationType(for: workout.category)

        let device = HKDevice(
            name: sensor?.name ?? "Heart Rate Monitor",
            manufacturer: sensor?.manufacturer,
            model: sensor?.model,
            hardwareVersion: nil,
            firmwareVersion: nil,
            softwareVersion: nil,
            localIdentifier: nil,
            udiDeviceIdentifier: nil
        )

        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: device)
        let start = workout.startDate
        let end = max(workout.endDate, start.addingTimeInterval(1))

        do {
            try await builder.beginCollection(at: start)

            var hkSamples: [HKSample] = samples
                .filter { $0.bpm > 0 && $0.timestamp >= start && $0.timestamp <= end }
                .map { pt in
                    HKQuantitySample(
                        type: heartRateType,
                        quantity: HKQuantity(unit: bpmUnit, doubleValue: Double(pt.bpm)),
                        start: pt.timestamp,
                        end: pt.timestamp,
                        device: device,
                        metadata: nil
                    )
                }

            if workout.activeCalories > 0 {
                hkSamples.append(HKQuantitySample(
                    type: activeEnergyType,
                    quantity: HKQuantity(unit: .kilocalorie(), doubleValue: workout.activeCalories),
                    start: start,
                    end: end,
                    device: device,
                    metadata: nil
                ))
            }

            if let run = workout.run, run.distanceM > 0 {
                hkSamples.append(HKQuantitySample(
                    type: HKQuantityType(.distanceWalkingRunning),
                    quantity: HKQuantity(unit: .meter(), doubleValue: run.distanceM),
                    start: start, end: end, device: device, metadata: nil))
            }

            if !hkSamples.isEmpty {
                let samplesToAdd = hkSamples
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    builder.add(samplesToAdd) { success, error in
                        if let error {
                            cont.resume(throwing: error)
                        } else if !success {
                            cont.resume(throwing: NSError(domain: "FightHealth", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Health rejected the workout samples"]))
                        } else {
                            cont.resume()
                        }
                    }
                }
            }

            var metadata: [String: Any] = [
                HKMetadataKeyExternalUUID: workout.id.uuidString,
                HKMetadataKeyIndoorWorkout: config.locationType != .outdoor,
                "FightDiscipline": workout.category.rawValue,
                "FightDrill": workout.drillTag.rawValue,
                "FightRPE": workout.rpe
            ]
            if !workout.notes.isEmpty {
                metadata["FightNotes"] = workout.notes
            }
            try await builder.addMetadata(metadata)

            try await builder.endCollection(at: end)
            let finished = try await builder.finishWorkout()
            // The route, so the run shows on a map in Fitness (and in Strava, via Health).
            if let hkWorkout = finished, route.count >= 2 {
                let routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: device)
                let locations = route.map { p in
                    CLLocation(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon),
                               altitude: p.alt ?? 0, horizontalAccuracy: 5, verticalAccuracy: p.alt == nil ? -1 : 10,
                               course: -1, speed: p.speed ?? -1, timestamp: start.addingTimeInterval(p.t))
                }
                try? await routeBuilder.insertRouteData(locations)
                _ = try? await routeBuilder.finishRoute(with: hkWorkout, metadata: nil)
            }

            savedWorkoutIDs.insert(workout.id)
            UserDefaults.standard.set(savedWorkoutIDs.map(\.uuidString), forKey: savedIDsKey)
            statusMessage = "Saved \(workout.category.rawValue) to Apple Health"
            return true
        } catch {
            builder.discardWorkout()
            statusMessage = "Apple Health save failed: \(error.localizedDescription)"
            return false
        }
    }

    static func activityType(for category: WorkoutCategory) -> HKWorkoutActivityType {
        switch category {
        case .muayThai, .kickboxing: return .kickboxing
        case .heavyBag, .padWork: return .boxing
        case .sparring: return .martialArts
        case .bjj: return .wrestling
        case .roadwork: return .running
        case .walk: return .walking
        case .conditioning: return .functionalStrengthTraining
        case .lthrTest: return .running
        }
    }

    static func locationType(for category: WorkoutCategory) -> HKWorkoutSessionLocationType {
        switch category {
        case .roadwork, .walk, .lthrTest: return .outdoor
        default: return .indoor
        }
    }
}
