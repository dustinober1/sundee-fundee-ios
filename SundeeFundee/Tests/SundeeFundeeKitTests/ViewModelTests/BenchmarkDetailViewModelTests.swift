import CloudKit
import Foundation
@testable import SundeeFundeeKit
import Testing

/// Reads and writes work (backed by the in-memory mock) but every delete fails.
private final class DeleteFailingClient: DataClientProtocol, @unchecked Sendable {
    let backing = MockCloudKitClient()

    func fetch<T>(
        recordType: String,
        predicate: NSPredicate,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] where T: Decodable & Sendable {
        try await backing.fetch(recordType: recordType, predicate: predicate, sortDescriptors: sortDescriptors)
    }

    func save<T>(_ records: [T], recordType: String) async throws where T: Encodable & Sendable {
        try await backing.save(records, recordType: recordType)
    }

    func delete(recordIDs: [CKRecord.ID], recordType: String) async throws {
        throw DataError.networkError(underlying: nil)
    }

    func deleteAllData() async throws {
        try await backing.deleteAllData()
    }
}

@Suite("BenchmarkDetailViewModel.deleteResult")
@MainActor
struct BenchmarkDetailViewModelTests {
    private let benchmarkId = "classic-fran"

    private func makeResult(id: String, score: Double, daysAgo: Int) -> BenchmarkResult {
        BenchmarkResult(
            id: id,
            benchmarkId: benchmarkId,
            benchmarkName: "Fran",
            score: score,
            date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
        )
    }

    @available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
    @Test("Deleting a result removes only that result from storage and the list")
    func deleteRemovesOnlyTheTargetedResult() async throws {
        let client = MockCloudKitClient()
        try await client.save(
            [makeResult(id: "keep", score: 130, daysAgo: 1), makeResult(id: "typo", score: 1250, daysAgo: 0)],
            recordType: "BenchmarkResult"
        )
        let viewModel = BenchmarkDetailViewModel(dataClient: client, healthClient: MockHealthKitClient())
        await viewModel.loadBenchmark(id: benchmarkId)
        #expect(viewModel.previousResults.count == 2)

        let deleted = await viewModel.deleteResult(resultId: "typo")

        #expect(deleted)
        #expect(viewModel.previousResults.map(\.id) == ["keep"])
        #expect(viewModel.errorMessage == nil)
        let stored: [BenchmarkResult] = try await client.fetchAll(recordType: "BenchmarkResult")
        #expect(stored.map(\.id) == ["keep"])
    }

    @available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
    @Test("A failed delete keeps the result and shows actionable copy")
    func failedDeleteKeepsResultAndReportsFriendlyError() async throws {
        let client = DeleteFailingClient()
        try await client.save([makeResult(id: "typo", score: 1250, daysAgo: 0)], recordType: "BenchmarkResult")
        let viewModel = BenchmarkDetailViewModel(dataClient: client, healthClient: MockHealthKitClient())
        await viewModel.loadBenchmark(id: benchmarkId)

        let deleted = await viewModel.deleteResult(resultId: "typo")

        #expect(!deleted)
        #expect(viewModel.previousResults.map(\.id) == ["typo"])
        #expect(viewModel.errorMessage == "We couldn't delete that result. Check your connection and try again.")
    }
}
