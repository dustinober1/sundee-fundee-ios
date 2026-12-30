import XCTest
@testable import SundeeFundeeKit

@MainActor
final class ExportViewModelTests: XCTestCase {
    func testAccountTransitionRejectsPreviouslyLoadedExport() async throws {
        let suite = "ExportLifecycle.\(UUID().uuidString)"
        let originalDefaults = SharedSnapshotStore.defaults
        SharedSnapshotStore.defaults = UserDefaults(suiteName: suite)!
        defer {
            SharedSnapshotStore.defaults = originalDefaults
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let viewModel = ExportViewModel(dataClient: MockCloudKitClient())
        await viewModel.loadExportData()
        XCTAssertNotNil(viewModel.exportedData)
        SharedSnapshotStore.clearAccountSnapshots()
        XCTAssertNil(viewModel.generateJSONFile())
        XCTAssertNil(viewModel.exportedData)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testLoadCategoryCountsPrefillsVisibleCounts() async throws {
        let client = MockCloudKitClient()
        try await client.save(
            Workout(
                id: "w1",
                date: Date(),
                name: "Test Workout",
                exercises: []
            ),
            recordType: "Workout"
        )
        try await client.save(
            OneRepMaxRecord(
                id: "orm1",
                exerciseName: "Back Squat",
                weight: 185,
                unit: .lbs,
                date: Date()
            ),
            recordType: "OneRepMaxRecord"
        )
        try await client.save(
            CycleSettingsRecord(
                averageCycleLengthDays: 28,
                lastPeriodStart: Date()
            ),
            recordType: "CycleSettings"
        )

        let viewModel = ExportViewModel(dataClient: client)

        await viewModel.loadCategoryCountsIfNeeded()

        XCTAssertEqual(viewModel.categoryCounts["Workouts"], 1)
        XCTAssertEqual(viewModel.categoryCounts["One Rep Maxes"], 1)
        XCTAssertEqual(viewModel.categoryCounts["Cycle Settings"], 1)
        XCTAssertEqual(viewModel.exportSections.count, RecordLifecycleRegistry.descriptors.count
                       + RecordLifecycleRegistry.localSurfaces.count)
        XCTAssertNil(viewModel.exportedData)
    }

    func testLoadExportDataPopulatesExportedDataAndGeneratesFile() async throws {
        let client = MockCloudKitClient()
        try await client.save(
            Workout(
                id: "w1",
                date: Date(),
                name: "Test Workout",
                exercises: []
            ),
            recordType: "Workout"
        )

        let viewModel = ExportViewModel(dataClient: client)

        await viewModel.loadExportData()

        XCTAssertNotNil(viewModel.exportedData)
        let fileURL = viewModel.generateJSONFile()
        XCTAssertNotNil(fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL?.path ?? ""))
    }

    func testPartialExportIsVisibleAndRetryClearsFailure() async throws {
        let client = MockCloudKitClient()
        client.setFetchFailure(true, for: "Workout")
        let viewModel = ExportViewModel(dataClient: client)

        await viewModel.loadCategoryCountsIfNeeded()

        XCTAssertGreaterThan(viewModel.failedSectionCount, 0)
        XCTAssertEqual(
            viewModel.exportSections.first { $0.id == "workout" }?.status,
            .failed
        )

        client.setFetchFailure(false, for: "Workout")
        await viewModel.retryFailedSections()

        XCTAssertEqual(viewModel.failedSectionCount, 0)
        XCTAssertEqual(
            viewModel.exportSections.first { $0.id == "workout" }?.status,
            .empty
        )
    }
}
