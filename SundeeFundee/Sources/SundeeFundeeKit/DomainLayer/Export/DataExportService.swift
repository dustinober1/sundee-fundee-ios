import Foundation

// MARK: - DataExportService

/// Fetches user records using the canonical lifecycle registry and produces an
/// `ExportedData` container for reports and the portable JSON export.
///
/// Every registry section is retained in the export with an explicit status.
/// A failed read is never represented as an empty-but-complete category.
public struct DataExportService: Sendable {
    // MARK: - Dependencies

    private let dataClient: DataClientProtocol
    private let workoutSessionStore: WorkoutSessionStore?
    private let presenceStore: (any PresenceLocalStoring)?
    private let ownerID: String?

    // MARK: - Initialization

    public init(dataClient: DataClientProtocol,
                workoutSessionStore: WorkoutSessionStore? = nil,
                presenceStore: (any PresenceLocalStoring)? = nil,
                ownerID: String? = nil) {
        self.dataClient = dataClient
        self.workoutSessionStore = workoutSessionStore
        self.presenceStore = presenceStore
        self.ownerID = ownerID
    }

    // MARK: - Public API

    /// Fetches every registry export section once. Typed report collections are
    /// decoded from those same source records, avoiding a second set of
    /// CloudKit requests and keeping report/export snapshots aligned.
    public func exportAll() async -> ExportedData {
        var sections = await fetchRegistrySections()
        sections += await fetchLocalSections()
        let sectionsByID = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })

        return ExportedData(
            workouts: decodeSection("workout", from: sectionsByID),
            oneRepMaxRecords: decodeSection("one-rep-max", from: sectionsByID),
            completedWorkoutRecords: decodeSection("completed-workout", from: sectionsByID),
            cyclePhaseInfo: decodeSection("cycle-phase", from: sectionsByID),
            benchmarkResults: decodeSection("benchmark-result", from: sectionsByID),
            injuries: decodeSection("injury", from: sectionsByID),
            painLogs: decodeSection("daily-pain", from: sectionsByID),
            celebrations: decodeSection("celebration-event", from: sectionsByID),
            enrolledPrograms: decodeSection("enrolled-program", from: sectionsByID),
            weeklyTrainingPlans: decodeSection("weekly-plan", from: sectionsByID),
            cycleSettings: (decodeSection("cycle-settings", from: sectionsByID) as [CycleSettingsRecord]).first,
            equipmentProfiles: decodeSection("equipment-profile", from: sectionsByID),
            workoutEffortLogs: decodeSection("workout-effort", from: sectionsByID),
            adaptationDecisionRecords: decodeSection("workout-adaptation", from: sectionsByID),
            symptomCheckInRecords: decodeSection("symptom-check-in", from: sectionsByID),
            returnToLiftingRampRecords: decodeSection("return-to-lifting-ramp", from: sectionsByID),
            buddyCheckInRecords: decodeSection("buddy-check-in", from: sectionsByID),
            registryVersion: RecordLifecycleRegistry.version,
            exportSections: sections
        )
    }

    /// Encodes a versioned, registry-backed export document to JSON with ISO
    /// 8601 dates and sorted keys. Legacy report-only collections are not
    /// duplicated in the file; all portable records are in `sections`.
    ///
    /// - Parameter data: The export data to encode.
    /// - Returns: JSON `Data`.
    /// - Throws: Encoding errors.
    public func encode(_ data: ExportedData) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(DataExportDocument(data: data))
    }

    // MARK: - Private Helpers

    private func decodeSection<Model: Decodable & Sendable>(
        _ sectionID: String,
        from sections: [String: ExportRecordSection]
    ) -> [Model] {
        guard let section = sections[sectionID],
              let canonicalSource = section.sources.first(where: {
                  $0.storageName == section.recordType && $0.status != .failed
              }) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return canonicalSource.records.compactMap { record in
            guard let data = try? record.encodedRecord() else { return nil }
            return try? decoder.decode(Model.self, from: data)
        }
    }

    private func fetchRegistrySections() async -> [ExportRecordSection] {
        let descriptors = RecordLifecycleRegistry.descriptors
        return await withTaskGroup(
            of: (Int, ExportRecordSection).self,
            returning: [ExportRecordSection].self
        ) { group in
            for (index, descriptor) in descriptors.enumerated() {
                group.addTask {
                    (index, await fetchRegistrySection(descriptor))
                }
            }

            var indexedSections: [(Int, ExportRecordSection)] = []
            for await section in group {
                indexedSections.append(section)
            }
            return indexedSections
                .sorted { $0.0 < $1.0 }
                .map(\.1)
        }
    }

    private func fetchRegistrySection(
        _ descriptor: RecordLifecycleDescriptor
    ) async -> ExportRecordSection {
        if case .notApplicable(let reason) = descriptor.exportPolicy {
            return ExportRecordSection(
                id: descriptor.id,
                displayName: descriptor.displayName,
                recordType: descriptor.cloudKitRecordType,
                schemaVersion: descriptor.schemaVersion,
                status: .notApplicable,
                reason: reason
            )
        }

        let isLocal = dataClient is any PersistedRecordTypeListing
        let sourceNames = [descriptor.cloudKitRecordType]
            + descriptor.aliases
                .filter {
                    ($0.includedInExport && $0.surface == .cloudKit)
                        || (isLocal && $0.surface == .guestLocal)
                }
                .map(\.storageName)

        var sources: [ExportedRecordSource] = []
        for storageName in sourceNames {
            do {
                let storedRecords = try await dataClient.fetchRawRecords(
                    recordType: storageName
                )
                let valid = storedRecords.allSatisfy { (try? descriptor.validate($0)) != nil }
                let records = storedRecords.map { record in
                    LifecycleRecord(id: record.id, fields: record.fields.filter {
                        !descriptor.exportOmittedFields.contains($0.key)
                    })
                }
                sources.append(
                    ExportedRecordSource(
                        storageName: storageName,
                        status: valid ? (records.isEmpty ? .empty : .complete) : .failed,
                        records: records.sorted { $0.id < $1.id },
                        failureMessage: valid ? nil : "Some stored records could not be validated. Original fields are retained."
                    )
                )
            } catch DataError.schemaNotDeployed
                where ReleaseFeatures.unreleasedRecordTypes.contains(storageName) {
                // The feature never shipped, so there is nothing to export.
                sources.append(
                    ExportedRecordSource(storageName: storageName, status: .empty)
                )
            } catch {
                // Do not serialize raw error details, which may contain
                // account or infrastructure information. The failure remains
                // explicit and retryable in both the manifest and UI.
                sources.append(
                    ExportedRecordSource(
                        storageName: storageName,
                        status: .failed,
                        failureMessage: "This section could not be read. Retry the export."
                    )
                )
            }
        }

        let failed = sources.contains { $0.status == .failed }
        let recordCount = sources.reduce(0) { $0 + $1.recordCount }
        return ExportRecordSection(
            id: descriptor.id,
            displayName: descriptor.displayName,
            recordType: descriptor.cloudKitRecordType,
            schemaVersion: descriptor.schemaVersion,
            status: failed ? .failed : (recordCount == 0 ? .empty : .complete),
            reason: failed
                ? "One or more registered storage sources could not be read."
                : nil,
            sources: sources,
            fieldSemantics: descriptor.exportOmittedFields.isEmpty
                ? "Field names and stored values are preserved from the app's record model."
                : "Stored values are preserved except access secrets: "
                    + descriptor.exportOmittedFields.sorted().joined(separator: ", ") + " are omitted."
        )
    }

    private func fetchLocalSections() async -> [ExportRecordSection] {
        var result: [ExportRecordSection] = []
        for surface in RecordLifecycleRegistry.localSurfaces {
            var records: [LifecycleRecord] = []
            var status: ExportSectionStatus = .notApplicable
            do {
                switch surface.id {
                case "workout-journal", "completion-claims":
                    if let workoutSessionStore {
                        let snapshot = try await workoutSessionStore.snapshot()
                        if surface.id == "workout-journal" {
                            records = try snapshot.checkpoints.map {
                                try portableRecord($0, id: $0.workout.id)
                            }
                        } else {
                            records = try snapshot.completionClaims.sorted {
                                ($0.workoutID, $0.effectKey) < ($1.workoutID, $1.effectKey)
                            }.map { try portableRecord($0, id: "\($0.workoutID):\($0.effectKey)") }
                        }
                        status = records.isEmpty ? .empty : .complete
                    }
                case "presence-cache":
                    if let presenceStore, let ownerID {
                        records = try await presenceStore.load(ownerID: ownerID).map {
                            try portableRecord($0, id: $0.id)
                        }
                        status = records.isEmpty ? .empty : .complete
                    }
                default: break
                }
            } catch {
                status = .failed
            }
            result.append(ExportRecordSection(
                id: surface.id, displayName: surface.name, recordType: surface.id,
                schemaVersion: 1, status: status,
                reason: status == .failed ? "Local storage could not be read. Retry the export." : surface.policy,
                sources: status == .notApplicable ? [] : [
                    ExportedRecordSource(storageName: surface.id, status: status, records: records)
                ]
            ))
        }
        return result
    }

    private func portableRecord<T: Encodable>(_ value: T, id: String) throws -> LifecycleRecord {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let fields = try JSONDecoder().decode([String: LifecycleJSONValue].self,
                                             from: encoder.encode(value))
        return LifecycleRecord(id: id, fields: fields)
    }
}
