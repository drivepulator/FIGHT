# FIGHT architecture

How FIGHT works and how its code is laid out. Read this before changing code, and update it in the same commit when a change makes it wrong. The formulas and thresholds are in [`METHODOLOGY.md`](METHODOLOGY.md); features are in the [README](../README.md). The sister app [LIFT](https://github.com/drivepulator/LIFT) has the same kind of file in `docs/ARCHITECTURE.md`.

## In one paragraph

FIGHT is an on-device kickboxing coach. It runs live sessions: round clock, a voice bag coach calling combos, and heart-rate cues. It reads a Bluetooth strap, AirPods motion, the microphone, GPS and an optional Logger box. It analyses every session (TRIMP, HRV, DFA α1, round stats) and keeps six fitness scores plus a daily readiness. It prescribes the next workout and plans a fight camp back from fight night. Data is JSON plus compressed sample archives in Application Support. There is no account and no server. Training load and readiness use the same model as LIFT, which adds its gym sessions through a shared file.

## Layout

| Path | What lives there |
|---|---|
| `Sources/App/` | Everything app-side: models, engines, views. About 25k lines. |
| `Sources/App/Family/` | `FamilyUI.swift` and `HoldCountdown.swift`, **copied from LIFT** with LIFT's `scripts/sync-family-ui.sh`. Don't edit them here; change them in LIFT and sync. `Theme.swift` defines `Brand` (red, `MoreSection` keys `fight.advanced.`) and the old names (`FightPrimaryButtonStyle`, `AdvancedSection`) as typealiases. |
| `Sources/PlanKit/` | Coach-written plans: `TrainingPlan`, `PlanBlock`, `ZoneTarget`, `Strike`, `BagTypes`, and `PlanTransfer` (`.fightplan` / `.fightresult` files, `fight://plan?d=` zlib links, QR). Raw enum values are a file format, so **never change them**. |
| `Sources/Shared/` | App + widget: `WorkoutActivityAttributes`, `LiveActivityIntents` (lock-screen round buttons). |
| `Sources/Widget/` | The workout Live Activity. |
| `Firmware/FightLogger/` | Arduino firmware for the FIGHT Logger (Seeed XIAO nRF52840). It forwards the strap's HR, stores every reading, and serves the missed seconds. Its protocol is mirrored in `LoggerProtocol.swift`. |
| `Tests/FIGHTTests/` | XCTest, 13 files: analysis, coach, camp, combos, plans and hostile input, routes, plyo, HR alerts and estimator, Logger, family link. |
| `project.yml` | XcodeGen. The `.xcodeproj` isn't committed. |
| `.github/workflows/build.yml` | macOS CI. It runs on pushes to `main`, or by hand: `gh workflow run build.yml --ref <branch>`. Tests, unsigned Release, ad-hoc codesign, `FIGHT-IPA` artifact. |

## Main parts

| Area | Files | How it works |
|---|---|---|
| App shell | `FightApp`, `NavigationShell` (`RootView`, `FightTabBar`: Corner · START · Record), `AppNavigation` (deep links, plan handoff), `OnboardingView`, `FirstRunModifier` | On launch and on return to the foreground: `syncFamily()`, then `refreshCoach()`. Both tabs stay alive. |
| Live session | `WorkoutSession` (2.2k lines), `LiveWorkoutView` | Owns the clock, rounds, plan blocks, pause/resume, get-ready countdown, nod to start, rest extension, Live Activity and crash drafts (`WorkoutDraft`, saved incrementally). `WorkoutFinalizer.makeWorkout` turns raw data into an analysed `SavedWorkout`. |
| Audio | `AudioCoachEngine`, `BagCoach` (`ComboGenerator`), `Encouragement`, `HRAlerts` | Separate players for combos, cues and bells. Phrases are pre-rendered and cached on disk (`VoiceDiskCache`). Combo picks are weighted toward combos not heard lately. Cues wait for gaps. HR alerts speak only after 20 s out of range, then every 90 s. |
| Sensors | `BLEHeartRateManager`, `HeadMotionTracker` (+ `NodDetector`, `JumpDetector`), `ImpactDetector`, `RunTracker` + `RouteMath`, `LoggerProtocol`, `HREstimator` | Standard HR profile 0x180D. Strap gaps: Logger readings first, then estimates (kept apart from real data, never counted as measured). |
| Analysis | `HRVMath`, `Models.FighterAnalytics`, `Insights` | RR clean/correct, RMSSD, DFA α1 → VT1, max surge. TRIMP, drift, EPOC, calories. Insights: gas tank, combo cost, benchmark, drivers, defence redline, records/badges, auto rounds, soreness. |
| Coach | `CoachEngine` | Six scores (28 days vs the 28 before), readiness, `prescribeNext`, the per-session `review`, and `trainingLoad` (Banister, includes LIFT's `GymLoad`s). Computed off the main thread in `WorkoutStore.refreshCoach` and cached (`coachReport`, `coachInsights`). |
| Camp and weight | `CampPlanner`, `CampView`, `CampCompare` (in `Insights`) | `buildPlan(profile:workouts:gym:)`: 4–16 weeks back from the fight. Base +8 %/wk, build +5 %/wk, every 4th week a deload at 0.7, peak 100/90 %, taper 65/50 %, fight week 40 %. Baseline = max(250, fitness × 7) and includes LIFT's gym work. `weightStatus`: 14-day trend, rapid-loss / urine / HRV warnings. |
| Plans | `PlanKit`, `PlanViews`, `PlanSupport` | Zone targets resolve to each fighter's own BPM. Imported values are clamped (`PlanBlock.Limits`), sizes are capped, and only https video links are kept. |
| Extras | `Plyo` (`PlyoLibrary`, `MixBuilder`, `PlyoScheduler`), `ReactionDrill`, `ReadinessCheckView`, `FightIntents`, `MorningReminder`, `WeeklyNudge`, `WeeklyReport` (PDF), `StoryShare` (Instagram), `FighterCard` | |
| Store | `WorkoutStore` (1.2k lines) | See below. |

## How the next workout is chosen (`CoachEngine.prescribeNext`)

1. Readiness < 35 or form < −30 → recovery walk.
2. Readiness < 55, ACWR > 1.5, or a hard session less than 24 h ago → technical flow rounds 5 × 3 min, staying under the top of zone 3.
3. Readiness ≥ 60 and `PlyoScheduler.suggest` → a plyo session.
4. Otherwise train the weakest score: anaerobic → bag power 10 × 30 s; stamina → 7 × 3 min with 30 s rest; recovery → stool-breathing rounds; aerobic (default) → 40 min zone 2 roadwork, capped at VT1.

## Store and data (`WorkoutStore`)

- Under Application Support (`internalDirectory`): `Profiles/fighter_profiles.json`, `Workouts/<id>.json` (metadata), `CompressedArchives/` (LZFSE heart-rate samples, cached in `SampleArchive`), `Routes/<id>.route`, `Readiness/readiness_checks.json`, `WeightCut/weigh_ins.json`, `Plans/plans.json`, `GhostOpponents/`. `Exports/` is in Documents. Backup = zip of the lot.
- Lists load record by record (`loadList`, `Lossy`). A damaged file is copied aside (`keepDamagedCopy`) before anything overwrites it.
- Several fighters (`profiles`, `activeProfileID`). Everything is filtered by `profileID`. Deleted items go to a 30-day trash. `loadSampleFighter` makes a demo profile.
- `readinessReadings` and `weighIns` are sorted newest first. `addWeighIn` keeps `profile.weightKg` equal to the newest weigh-in.
- `WeighIn.source`: nil = typed into FIGHT, `"health"`, `"lift"`. Only `isOwn` weigh-ins are sent to LIFT.
- Changing anything the coach reads bumps `dataVersion`; call `refreshCoach()` (cheap, keyed) and `publishFamily()`.

## Shared model with LIFT (keep identical)

**Load.** One unit for every session: Banister TRIMP and/or session RPE × min × 0.25. Fitness moves 1/42 of the way to each day's load, fatigue 1/7. Form = fitness − fatigue.

**Readiness** (0–100; weights renormalised over the parts that have data):

| Part | worst → best | Weight |
|---|---|---|
| Form | −30 → +10 | 30 % |
| HRV trend: 7-day mean ln HRV (today included) vs days 7–60, in SDs; changes under 0.5 SD count as 0. Fewer than 7 older checks: today vs the last 14 | −2 → +0.5 | 25 % |
| Resting HR vs the last 30 days | +8 → −2 bpm | 15 % |
| Sleep points (4.5 → 8 h = 1 → 5) + (6 − soreness) | 2 → 10 | 15 % (LIFT splits it 7.5 + 7.5, or gives all 15 to whichever part is known) |
| Hours since the last hard session ended | 12 → 48 | 15 % |
| Morning jump (FIGHT only, AirPods) | 0.85 → 1.02 | 10 % |

Verdicts: 75+ primed, 55–74 good, 35–54 easy, below 35 recover.

**Hard session.** A gym session with effort 8+ (`Load.isHard`). A FIGHT session with ≥ 20 % of its time in zones 4–5 or a load ≥ 90 (`CoachEngine.isHardSession`). Each app sends `hard` with its sessions; the other uses it as sent.

## Family link contract (`family.json` in App Group `group.com.shon.family`)

- `FamilyFile { version, apps: [String: FamilyEntry] }`, with keys `"lift"`, `"fight"` and `"feast"`. Each app rewrites **only its own entry** (`FamilyLink.merged`).
- `FamilyEntry`: `updated`, `readiness`, `check` (today's morning check; HRV only when it's strap RMSSD), `fightDate`, `sessions` (last 28 days, each with `kind`, `rpe`, `averageHR`, `legs`, `load`, `hard`), `bodyWeight` + `bodyWeightDate` (the latest weigh-in **typed into that app**, never an imported one), `upcoming` (optional: LIFT's planned sessions for the next 7 days, read by FEAST; FIGHT only carries it, but must decode it, because it rewrites the file through its own structs).
- LIFT takes from FIGHT: fight sessions (preferred over Health for the same day), the fight date (if new and ahead), today's check if LIFT has none, and weigh-ins (merged as source `.fight`).
- FIGHT takes from LIFT: gym loads (`GymLoad`, used in fitness/fatigue, readiness and the camp plan), today's check if FIGHT has none, and a weigh-in for a day FIGHT has none.
- FIGHT takes from FEAST: a weigh-in for a day FIGHT has none (source `"feast"`). FEAST reads FIGHT's sessions and fight date to set food targets.
- Fallback without the App Group: Apple Health. LIFT saves strength workouts with metadata `LiftSession` and `LiftRPE`, and reads kickboxing/martial-arts workouts, body mass, sleep, resting HR and HRV (SDNN).
- Adding a field: make it optional (old files still decode), add it to all three repos' `FamilyLink.swift` (LIFT `Sources/LiftKit/`, FEAST `Sources/FeastKit/`), and add a test in each.

## Conventions

- Design rule: one main action per screen, big glove-friendly controls (hold to end), pre-fill, tuck advanced options away. Brand colour is red.
- Pure logic lives in `enum`/`struct` types with a test (`CoachEngine`, `CampPlanner`, `HRVMath`, `RouteMath`, `PlanTransfer`, the detectors). Views stay thin.
- New persisted fields are optional or defaulted, so old files decode. Plan and strike raw values never change.
- No Xcode in the cloud environment: CI is the build. Push a branch, run `gh workflow run build.yml --ref <branch>`, then fast-forward `main`.
- Commits: author and committer are the repo owner only, with no attribution trailers.
