import Testing
import Foundation
import CloudKit
@testable import SundeeFundeeKit

// MARK: - Test Helpers

private let calendar = Calendar.current

/// Anchors fixture dates to *now* so relative windows (lastSixMonths, etc.)
/// never age fixtures out of range the way hardcoded dates did (the 2026-03-01
/// fixtures fell outside the six-month cutoff in September 2026).
private func daysAgo(_ days: Int) -> Date {
    let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    return calendar.date(byAdding: .day, value: -days, to: noon)!
}

private func monthsAgo(_ months: Int) -> Date {
    let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    return calendar.date(byAdding: .month, value: -months, to: noon)!
}

private func makeWorkout(
    date: Date,
    completedAt: Date? = nil,
    volume: Double = 0
) -> Workout {
    let sets: [ExerciseSet]
    if volume > 0 {
        sets = [ExerciseSet(
            reps: 1,
            prescribedWeight: volume,
            type: .fixed,
            completedWeight: volume,
            isComplete: completedAt != nil
        )]
    } else {
        sets = []
    }
    return Workout(
        id: UUID().uuidString,
        date: date,
        name: "Test Workout",
        exercises: [
            Exercise(
                id: UUID().uuidString,
                name: "Squat",
                category: .compound,
                bodyweight: 0,
                targetSets: sets
            )
        ],
        completedAt: completedAt
    )
}

private func makeORM(
    exerciseName: String,
    weight: Double,
    unit: WeightUnit = .lbs,
    date: Date
) -> OneRepMaxRecord {
    OneRepMaxRecord(
        id: UUID().uuidString,
        exerciseName: exerciseName,
        weight: weight,
        unit: unit,
        date: date
    )
}

private func makeCyclePhase(
    phase: CyclePhase,
    start: Date,
    end: Date,
    confidence: Double = 0.9
) -> CyclePhaseInfo {
    CyclePhaseInfo(
        phase: phase,
        confidence: confidence,
        startDate: start,
        endDate: end
    )
}

// MARK: - AnalyticsViewModel Tests

@Suite("AnalyticsViewModel")
@MainActor
struct AnalyticsViewModelTests {

    // MARK: - Helpers

    /// Creates a ViewModel with seeded mock data.
    private func makeViewModel(
        ormRecords: [OneRepMaxRecord] = [],
        workouts: [Workout] = [],
        phases: [CyclePhaseInfo] = []
    ) async throws -> AnalyticsViewModel {
        let mockData = MockCloudKitClient()

        // Seed mock data client with records
        try await mockData.save(ormRecords, recordType: "OneRepMaxRecord")
        try await mockData.save(workouts, recordType: "Workout")
        try await mockData.save(phases, recordType: "CyclePhaseInfo")

        return AnalyticsViewModel(
            dataClient: mockData
        )
    }

    // MARK: - Data Loading

    @Test("loadAnalytics fetches and populates all chart data")
    func testLoadAnalytics() async throws {
        let recent = daysAgo(5)

        let orm = makeORM(exerciseName: "Squat", weight: 200, date: recent)
        let workout = makeWorkout(date: recent, completedAt: recent, volume: 5000)

        let vm = try await makeViewModel(
            ormRecords: [orm],
            workouts: [workout]
        )
        await vm.loadAnalytics()

        #expect(vm.strengthData.count == 1)
        #expect(vm.strengthData.first?.exerciseName == "Squat")
        #expect(vm.strengthData.first?.weight == 200)
        #expect(vm.volumeData.count == 1)
        #expect(vm.volumeData.first?.totalVolume == 5000)
        #expect(vm.frequencyData.count == 1)
        #expect(vm.availableExercises == ["Squat"])
        #expect(vm.errorMessage == nil)
    }

    // MARK: - Empty Data

    @Test("loadAnalytics handles empty data gracefully")
    func testEmptyData() async throws {
        let vm = try await makeViewModel()
        await vm.loadAnalytics()

        #expect(vm.strengthData.isEmpty)
        #expect(vm.volumeData.isEmpty)
        #expect(vm.frequencyData.isEmpty)
        #expect(vm.cycleData.isEmpty)
        #expect(vm.availableExercises.isEmpty)
        #expect(vm.errorMessage == nil)
        #expect(vm.isLoading == false)
    }

    // MARK: - Time Range Change

    @Test("changing time range triggers re-aggregation")
    func testTimeRangeChange() async throws {
        let recent = daysAgo(5)
        let old = monthsAgo(8)

        let recentORM = makeORM(exerciseName: "Squat", weight: 200, date: recent)
        let oldORM = makeORM(exerciseName: "Squat", weight: 150, date: old)

        let vm = try await makeViewModel(
            ormRecords: [recentORM, oldORM]
        )
        await vm.loadAnalytics()

        // Default is lastSixMonths — old record should be excluded
        #expect(vm.strengthData.count == 1)
        #expect(vm.strengthData.first?.weight == 200)

        // Switch to allTime — both records should appear
        vm.selectedTimeRange = .allTime
        #expect(vm.strengthData.count == 2)
    }

    // MARK: - Exercise Selection

    @Test("selectExercise filters strength data to single exercise")
    func testExerciseSelection() async throws {
        let date = daysAgo(5)

        let squatORM = makeORM(exerciseName: "Squat", weight: 200, date: date)
        let benchORM = makeORM(exerciseName: "Bench Press", weight: 150, date: date)

        let vm = try await makeViewModel(
            ormRecords: [squatORM, benchORM]
        )
        await vm.loadAnalytics()

        // Initially all exercises shown
        #expect(vm.strengthData.count == 2)

        // Select squat
        vm.selectExercise("Squat")
        #expect(vm.strengthData.count == 1)
        #expect(vm.strengthData.first?.exerciseName == "Squat")

        // Deselect
        vm.selectExercise(nil)
        #expect(vm.strengthData.count == 2)
    }

    @Test("availableExercises contains sorted unique exercise names")
    func testAvailableExercises() async throws {
        let date = daysAgo(5)

        let orm1 = makeORM(exerciseName: "Deadlift", weight: 250, date: date)
        let orm2 = makeORM(exerciseName: "Squat", weight: 200, date: date)
        let orm3 = makeORM(exerciseName: "Squat", weight: 210, date: date) // duplicate name

        let vm = try await makeViewModel(
            ormRecords: [orm1, orm2, orm3]
        )
        await vm.loadAnalytics()

        #expect(vm.availableExercises == ["Deadlift", "Squat"])
    }

    // MARK: - Cycle Data

    @Test("cycle data is always available when phase data exists")
    func testCycleDataAlwaysAvailable() async throws {
        let date = daysAgo(5)
        let phaseStart = daysAgo(10)
        let phaseEnd = daysAgo(3)
        let phase = makeCyclePhase(phase: .follicular, start: phaseStart, end: phaseEnd)
        let workout = makeWorkout(date: date, completedAt: date, volume: 3000)

        let vm = try await makeViewModel(
            workouts: [workout],
            phases: [phase]
        )
        await vm.loadAnalytics()

        #expect(vm.cycleData.count == 1)
        #expect(vm.cycleData.first?.phase == .follicular)
    }

    @Test("cycle data shows luteal phase correlation")
    func testCycleDataLutealPhase() async throws {
        let date = daysAgo(5)
        let phaseStart = daysAgo(10)
        let phaseEnd = daysAgo(3)
        let phase = makeCyclePhase(phase: .luteal, start: phaseStart, end: phaseEnd)
        let workout = makeWorkout(date: date, completedAt: date, volume: 4000)

        let vm = try await makeViewModel(
            workouts: [workout],
            phases: [phase]
        )
        await vm.loadAnalytics()

        #expect(vm.cycleData.count == 1)
        #expect(vm.cycleData.first?.phase == .luteal)
    }

    // MARK: - Error Handling

    @Test("loadAnalytics sets errorMessage when data client throws")
    func testErrorHandling() async throws {
        let throwingDataClient = ThrowingMockDataClient()

        let vm = AnalyticsViewModel(
            dataClient: throwingDataClient
        )
        await vm.loadAnalytics()

        #expect(vm.errorMessage != nil)
        #expect(vm.strengthData.isEmpty)
        #expect(vm.volumeData.isEmpty)
        #expect(vm.frequencyData.isEmpty)
        #expect(vm.cycleData.isEmpty)
        #expect(vm.isLoading == false)
    }

    @Test("isLoading is reset to false after error")
    func testLoadingStateAfterError() async throws {
        let throwingDataClient = ThrowingMockDataClient()

        let vm = AnalyticsViewModel(
            dataClient: throwingDataClient
        )

        #expect(vm.isLoading == false)
        await vm.loadAnalytics()
        #expect(vm.isLoading == false)
    }

    // MARK: - Time Range + Exercise Interaction

    @Test("changing time range preserves exercise filter")
    func testTimeRangeChangePreservesExerciseFilter() async throws {
        let recent = daysAgo(5)
        let old = monthsAgo(8)

        let squatRecent = makeORM(exerciseName: "Squat", weight: 200, date: recent)
        let benchRecent = makeORM(exerciseName: "Bench", weight: 150, date: recent)
        let squatOld = makeORM(exerciseName: "Squat", weight: 170, date: old)

        let vm = try await makeViewModel(
            ormRecords: [squatRecent, benchRecent, squatOld]
        )
        await vm.loadAnalytics()

        // Filter to squat
        vm.selectExercise("Squat")
        #expect(vm.strengthData.count == 1)
        #expect(vm.strengthData.first?.exerciseName == "Squat")

        // Expand time range — should still be filtered to squat
        vm.selectedTimeRange = .allTime
        let squatPoints = vm.strengthData.filter { $0.exerciseName == "Squat" }
        #expect(squatPoints.count == 2)
        #expect(vm.strengthData.count == 2)
    }

    // MARK: - Cycle Data on Time Range Change

    @Test("cycle data is recalculated on time range change")
    func testCycleDataOnTimeRangeChange() async throws {
        let date = daysAgo(5)
        let phase = makeCyclePhase(phase: .luteal, start: date, end: date)
        let workout = makeWorkout(date: date, completedAt: date, volume: 3000)

        let vm = try await makeViewModel(
            workouts: [workout],
            phases: [phase]
        )
        await vm.loadAnalytics()

        #expect(vm.cycleData.count == 1)

        vm.selectedTimeRange = .allTime
        #expect(vm.cycleData.count == 1)
    }
}

// MARK: - Throwing Mock Data Client

/// A data client that always throws, used for error handling tests.
private final class ThrowingMockDataClient: DataClientProtocol, @unchecked Sendable {
    func fetch<T>(
        recordType: String,
        predicate: NSPredicate,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] where T: Decodable & Sendable {
        throw DataError.networkError(underlying: nil)
    }

    func save<T>(
        _ records: [T],
        recordType: String
    ) async throws where T: Encodable & Sendable {
        throw DataError.networkError(underlying: nil)
    }

    func delete(
        recordIDs: [CKRecord.ID],
        recordType: String
    ) async throws {
        throw DataError.networkError(underlying: nil)
    }

    func deleteAllData() async throws {
        throw DataError.networkError(underlying: nil)
    }
}
