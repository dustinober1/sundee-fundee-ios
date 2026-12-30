import Foundation
import Testing
@testable import SundeeFundeeKit

// MARK: - DataExportServiceTests

@Suite("DataExportService")
struct DataExportServiceTests {

    // MARK: - Helper: Seeded Mock

    /// Creates a `MockCloudKitClient` seeded with one record of each type.
    private func seedAllTypes(_ client: MockCloudKitClient) async throws {
        let workout = Workout(
            id: "w1",
            date: Date(),
            name: "Test WOD",
            exercises: [],
            duration: 15
        )
        try await client.save([workout], recordType: "Workout")

        let orm = OneRepMaxRecord(
            id: "orm1",
            exerciseName: "Back Squat",
            weight: 225,
            unit: .lbs,
            date: Date()
        )
        try await client.save([orm], recordType: "OneRepMaxRecord")

        let completed = CompletedWorkoutRecord(
            id: "cw1",
            name: "Fran",
            date: Date(),
            duration: 180,
            exerciseNames: ["Thruster", "Pull-Up"],
            isComplete: true
        )
        try await client.save([completed], recordType: "CompletedWorkoutRecord")

        let phase = CyclePhaseInfo(
            phase: .follicular,
            confidence: 0.9,
            startDate: Date(),
            endDate: Date().addingTimeInterval(86400 * 7)
        )
        try await client.save([phase], recordType: "CyclePhaseInfo")

        let settings = CycleSettingsRecord(
            averageCycleLengthDays: 28,
            lastPeriodStart: Date()
        )
        try await client.save([settings], recordType: "CycleSettings")

        let benchmark = BenchmarkResult(
            id: "br1",
            benchmarkId: "bench-1",
            benchmarkName: "Fran",
            score: 180,
            date: Date()
        )
        try await client.save([benchmark], recordType: "BenchmarkResult")

        let injury = Injury(
            id: "inj1",
            locationIds: "knee",
            name: "Patellar Tendinitis",
            recoveryPhase: .acute,
            dateCreated: Date(),
            phaseUpdated: Date()
        )
        try await client.save([injury], recordType: "Injury")

        let painLog = DailyPainLog(
            id: "pl1",
            locationIds: "knee",
            intensity: 3,
            painType: .dull,
            date: Date()
        )
        try await client.save([painLog], recordType: "DailyPainLog")

        let celebration = CelebrationEventRecord(
            id: "ce1",
            description: "First muscle-up!",
            date: Date()
        )
        try await client.save([celebration], recordType: "CelebrationEventRecord")

        let program = EnrolledProgramRecord(
            id: "ep1",
            name: "Starting Strength",
            isActive: true
        )
        try await client.save([program], recordType: "EnrolledProgramRecord")

        let weeklyPlan = WeeklyTrainingPlan(
            weekStartDate: Date(),
            targetWorkoutCount: 3,
            preferredWeekdays: [2, 4, 6]
        )
        try await client.save([weeklyPlan], recordType: "WeeklyTrainingPlan")

        let equipmentProfile = EquipmentProfile(
            id: "ep1",
            name: "Gym",
            equipmentRaw: EquipmentAccess.fullGym.rawValue,
            isDefault: true,
            sortOrder: 0,
            dateCreated: Date(),
            dateUpdated: Date()
        )
        try await client.save([equipmentProfile], recordType: "EquipmentProfile")

        let effortLog = WorkoutEffortLog(
            workoutID: "w1",
            exerciseName: "Back Squat",
            setID: "s1",
            rpe: 8,
            note: nil
        )
        try await client.save([effortLog], recordType: "WorkoutEffortLog")

        let adaptation = WorkoutAdaptationDecisionRecord(
            workoutID: "w1",
            originalWorkoutJSON: "{}",
            adaptedWorkoutJSON: "{}",
            reasonIDs: ["recovery"],
            reasonText: ["Low recovery"]
        )
        try await client.save([adaptation], recordType: "WorkoutAdaptationDecisionRecord")

        let symptom = SymptomCheckInRecord(
            symptomDate: Date(),
            cramps: 3,
            fatigue: 5,
            soreness: 2,
            energy: 7,
            notes: nil
        )
        try await client.save([symptom], recordType: "SymptomCheckInRecord")

        let rampRecord = ReturnToLiftingRampRecord(
            locationIds: "knee",
            movementPatternRaw: "squat",
            currentWeek: 1,
            maxLoadPercent: 0.5,
            maxWorkingSets: 3
        )
        try await client.save([rampRecord], recordType: "ReturnToLiftingRampRecord")

        let buddyCheckIn = BuddyCheckInRecord(
            id: "bci1",
            threadID: "thread1",
            displayName: "Alex",
            statusRaw: "completed",
            message: "Great session!",
            checkInDate: Date(),
            dateCreated: Date()
        )
        try await client.save([buddyCheckIn], recordType: "BuddyCheckInRecord")
    }

    // MARK: - Tests

    @Test("Export all fetches all record types")
    func testExportAllFetchesAllRecordTypes() async throws {
        let client = MockCloudKitClient()
        try await seedAllTypes(client)

        let service = DataExportService(dataClient: client)
        let data = await service.exportAll()

        #expect(data.workouts.count == 1)
        #expect(data.oneRepMaxRecords.count == 1)
        #expect(data.completedWorkoutRecords.count == 1)
        #expect(data.cyclePhaseInfo.count == 1)
        #expect(data.cycleSettings != nil)
        #expect(data.benchmarkResults.count == 1)
        #expect(data.injuries.count == 1)
        #expect(data.painLogs.count == 1)
        #expect(data.celebrations.count == 1)
        #expect(data.enrolledPrograms.count == 1)
        #expect(data.weeklyTrainingPlans.count == 1)
        #expect(data.equipmentProfiles.count == 1)
        #expect(data.workoutEffortLogs.count == 1)
        #expect(data.adaptationDecisionRecords.count == 1)
        #expect(data.symptomCheckInRecords.count == 1)
        #expect(data.returnToLiftingRampRecords.count == 1)
        #expect(data.buddyCheckInRecords.count == 1)
    }

    @Test("Category counts include cycle settings")
    func testCategoryCountsIncludeCycleSettings() async throws {
        let client = MockCloudKitClient()
        try await seedAllTypes(client)

        let service = DataExportService(dataClient: client)
        let data = await service.exportAll()

        #expect(data.categoryCounts["Cycle Phases"] == 1)
        #expect(data.categoryCounts["Cycle Settings"] == 1)
        #expect(data.categoryCounts["Weekly Plans"] == 1)
        #expect(data.categoryCounts["Equipment Profiles"] == 1)
        #expect(data.categoryCounts["Effort Logs"] == 1)
        #expect(data.categoryCounts["Adaptation Decisions"] == 1)
        #expect(data.categoryCounts["Symptom Check-Ins"] == 1)
        #expect(data.categoryCounts["Return-to-Lifting Ramps"] == 1)
        #expect(data.categoryCounts["Buddy Check-Ins"] == 1)
    }

    @Test("Export with empty data returns empty arrays and no crash")
    func testExportAllWithEmptyData() async {
        let client = MockCloudKitClient()
        let service = DataExportService(dataClient: client)

        let data = await service.exportAll()

        #expect(data.workouts.isEmpty)
        #expect(data.oneRepMaxRecords.isEmpty)
        #expect(data.completedWorkoutRecords.isEmpty)
        #expect(data.cyclePhaseInfo.isEmpty)
        #expect(data.cycleSettings == nil)
        #expect(data.benchmarkResults.isEmpty)
        #expect(data.injuries.isEmpty)
        #expect(data.painLogs.isEmpty)
        #expect(data.celebrations.isEmpty)
        #expect(data.enrolledPrograms.isEmpty)
        #expect(data.weeklyTrainingPlans.isEmpty)
        #expect(data.equipmentProfiles.isEmpty)
        #expect(data.workoutEffortLogs.isEmpty)
        #expect(data.adaptationDecisionRecords.isEmpty)
        #expect(data.symptomCheckInRecords.isEmpty)
        #expect(data.returnToLiftingRampRecords.isEmpty)
        #expect(data.buddyCheckInRecords.isEmpty)
        #expect(data.categoryCounts["Cycle Settings"] == 0)
    }

    @Test("Export tolerates partial failures — seeded types appear, unseeded are empty")
    func testExportAllToleratesPartialFailures() async throws {
        let client = MockCloudKitClient()

        // Only seed workouts and injuries
        let workout = Workout(id: "w1", date: Date(), name: "Partial", exercises: [], duration: 10)
        try await client.save([workout], recordType: "Workout")

        let injury = Injury(
            id: "inj1",
            locationIds: "shoulder",
            name: "Rotator cuff",
            recoveryPhase: .rehab,
            dateCreated: Date(),
            phaseUpdated: Date()
        )
        try await client.save([injury], recordType: "Injury")

        let service = DataExportService(dataClient: client)
        let data = await service.exportAll()

        // Seeded types should have data
        #expect(data.workouts.count == 1)
        #expect(data.injuries.count == 1)

        // Unseeded types should be empty (not crash)
        #expect(data.oneRepMaxRecords.isEmpty)
        #expect(data.completedWorkoutRecords.isEmpty)
        #expect(data.cyclePhaseInfo.isEmpty)
        #expect(data.benchmarkResults.isEmpty)
        #expect(data.painLogs.isEmpty)
        #expect(data.celebrations.isEmpty)
        #expect(data.enrolledPrograms.isEmpty)
        #expect(data.weeklyTrainingPlans.isEmpty)
        #expect(data.equipmentProfiles.isEmpty)
        #expect(data.workoutEffortLogs.isEmpty)
        #expect(data.adaptationDecisionRecords.isEmpty)
        #expect(data.symptomCheckInRecords.isEmpty)
        #expect(data.returnToLiftingRampRecords.isEmpty)
        #expect(data.buddyCheckInRecords.isEmpty)
        #expect(data.cycleSettings == nil)
    }

    @Test("Encode produces valid JSON that parses as a dictionary")
    func testEncodeProducesValidJSON() throws {
        let client = MockCloudKitClient()
        let service = DataExportService(dataClient: client)
        let data = ExportedData.current()

        let jsonData = try service.encode(data)

        // Should parse as a JSON object (dictionary)
        let parsed = try JSONSerialization.jsonObject(with: jsonData)
        #expect(parsed is [String: Any])
    }

    @Test("Encoded JSON contains a versioned manifest and registry sections")
    func testEncodedJSONContainsExpectedKeys() throws {
        let client = MockCloudKitClient()
        let service = DataExportService(dataClient: client)
        let data = ExportedData.current()

        let jsonData = try service.encode(data)
        let parsed = try JSONSerialization.jsonObject(with: jsonData) as! [String: Any]

        let alwaysPresentKeys: Set<String> = [
            "appVersion",
            "completeness",
            "exportDate",
            "registryVersion",
            "schemaVersion",
            "sections",
        ]
        #expect(alwaysPresentKeys.isSubset(of: parsed.keys))
        #expect(parsed["schemaVersion"] as? Int == ExportedData.exportSchemaVersion)
        #expect(parsed["registryVersion"] as? Int == RecordLifecycleRegistry.version)
        #expect(parsed["completeness"] as? String == "complete")
        #expect((parsed["sections"] as? [[String: Any]])?.isEmpty == true)
    }

    @Test("Export sections are generated from the full lifecycle registry")
    func testExportSectionsCoverTheLifecycleRegistry() async throws {
        let client = MockCloudKitClient()
        let fixtures = try lifecycleMigrationFixtures()
        for descriptor in RecordLifecycleRegistry.exportDescriptors {
            let fields = try JSONDecoder().decode([String: LifecycleJSONValue].self,
                                                  from: #require(fixtures[descriptor.id]))
            let id: String
            if case .string(let existing)? = fields["id"] { id = existing }
            else { id = "fixture-\(descriptor.id)" }
            try await client.saveRawRecords(
                [LifecycleRecord(id: id, fields: fields)],
                recordType: descriptor.cloudKitRecordType
            )
        }

        let data = await DataExportService(dataClient: client).exportAll()

        #expect(data.exportSections.map(\.id) == RecordLifecycleRegistry.descriptors.map(\.id)
                + RecordLifecycleRegistry.localSurfaces.map(\.id))
        for descriptor in RecordLifecycleRegistry.descriptors {
            let section = try #require(data.exportSections.first { $0.id == descriptor.id })
            switch descriptor.exportPolicy {
            case .include:
                #expect(section.status == .complete)
                #expect(section.recordCount == 1)
                #expect(section.sources.contains {
                    $0.storageName == descriptor.cloudKitRecordType
                        && $0.records.count == 1
                })
            case .notApplicable:
                #expect(section.status == .notApplicable)
                #expect(section.recordCount == 0)
                #expect(section.reason != nil)
            }
        }
        let pod = try #require(data.exportSections.first { $0.id == "accountability-pod" })
        #expect(pod.sources.flatMap(\.records).allSatisfy { $0.fields["inviteCode"] == nil })
        #expect(pod.fieldSemantics.contains("inviteCode"))
    }

    @Test("A failed registry fetch is marked partial and can be retried")
    func testExportFetchFailureIsVisibleAndRetryable() async throws {
        let client = MockCloudKitClient()
        try await client.save(
            Workout(id: "w1", date: Date(), name: "Partial export fixture", exercises: []),
            recordType: "Workout"
        )
        client.setFetchFailure(true, for: "Workout")

        let service = DataExportService(dataClient: client)
        let partial = await service.exportAll()
        let workoutSection = try #require(partial.exportSections.first { $0.id == "workout" })
        #expect(workoutSection.status == .failed)
        #expect(workoutSection.sources.first?.status == .failed)
        #expect(workoutSection.sources.first?.failureMessage != nil)
        #expect(workoutSection.recordCount == 0)

        let partialJSON = try service.encode(partial)
        let jsonDecoder = JSONDecoder()
        jsonDecoder.dateDecodingStrategy = .iso8601
        let partialDocument = try jsonDecoder.decode(
            DataExportDocument.self,
            from: partialJSON
        )
        #expect(partialDocument.completeness == .partial)
        #expect(partialDocument.sections.first { $0.id == "workout" }?.status == .failed)

        client.setFetchFailure(false, for: "Workout")
        let retried = await service.exportAll()
        let retriedWorkoutSection = try #require(
            retried.exportSections.first { $0.id == "workout" }
        )
        #expect(retriedWorkoutSection.status == .complete)
        #expect(retriedWorkoutSection.recordCount == 1)
    }

    @Test("Record types from held-back features do not make an export partial")
    func testExportToleratesMissingUnreleasedRecordTypes() async throws {
        let client = MockCloudKitClient()
        for recordType in ReleaseFeatures.unreleasedRecordTypes {
            client.setFetchFailure(
                true,
                for: recordType,
                error: .schemaNotDeployed(recordType: recordType, detail: "missing")
            )
        }
        let service = DataExportService(dataClient: client)

        let data = await service.exportAll()
        #expect(!data.exportSections.contains { $0.status == .failed })
        #expect(data.exportSections.first { $0.id == "accountability-pod" }?.status == .empty)

        // Released types and other pod errors must still be reported.
        client.setFetchFailure(
            true,
            for: "Workout",
            error: .schemaNotDeployed(recordType: "Workout", detail: "missing")
        )
        client.setFetchFailure(true, for: PodEncouragement.recordType)
        let failing = await service.exportAll()
        let failedIDs = failing.exportSections.filter { $0.status == .failed }.map(\.id)
        #expect(Set(failedIDs) == ["workout", "pod-encouragement"])
    }

    @Test("Registry export includes manual period logs without exporting public tokens")
    func testExportIncludesPeriodLogsAndExcludesPublicSharedRecords() async throws {
        let client = MockCloudKitClient()
        try await client.save(
            PeriodLogRecord(
                id: "period-1",
                startDate: Date(timeIntervalSince1970: 1_753_528_400)
            ),
            recordType: "PeriodLogRecord"
        )
        try await client.save(
            ChallengeInvite(
                id: "invite-private",
                inviteToken: "SECRET-TOKEN",
                template: ChallengeShareTemplate(
                    challengeType: .lifetimeVolume,
                    title: "Shared challenge",
                    createdByUserID: "account-a"
                ),
                createdByUserID: "account-a"
            ),
            recordType: "ChallengeInvite"
        )

        let service = DataExportService(dataClient: client)
        let data = await service.exportAll()
        let periodSection = try #require(data.exportSections.first { $0.id == "period-log" })
        let publicSection = try #require(data.exportSections.first { $0.id == "challenge-invite" })
        #expect(periodSection.status == .complete)
        #expect(periodSection.recordCount == 1)
        #expect(publicSection.status == .notApplicable)

        let json = try service.encode(data)
        let text = try #require(String(data: json, encoding: .utf8))
        #expect(!text.contains("SECRET-TOKEN"))
        #expect(text.contains("PeriodLogRecord"))
    }

    @Test("JSON structure with multiple records — 3 workouts")
    func testJSONStructureWithMultipleRecords() async throws {
        let client = MockCloudKitClient()

        // Seed 3 workouts
        for i in 1...3 {
            let workout = Workout(
                id: "w\(i)",
                date: Date(),
                name: "WOD \(i)",
                exercises: [],
                duration: 10 * i
            )
            try await client.save([workout], recordType: "Workout")
        }

        let service = DataExportService(dataClient: client)
        let exported = await service.exportAll()

        #expect(exported.workouts.count == 3)

        let jsonData = try service.encode(exported)
        let parsed = try JSONSerialization.jsonObject(with: jsonData) as! [String: Any]

        let sections = parsed["sections"] as! [[String: Any]]
        let workoutSection = try #require(sections.first {
            $0["id"] as? String == "workout"
        })
        let sources = try #require(workoutSection["sources"] as? [[String: Any]])
        let workoutSource = try #require(sources.first {
            $0["storageName"] as? String == "Workout"
        })
        let workoutsArray = try #require(workoutSource["records"] as? [[String: Any]])
        #expect(workoutsArray.count == 3)
    }
}
