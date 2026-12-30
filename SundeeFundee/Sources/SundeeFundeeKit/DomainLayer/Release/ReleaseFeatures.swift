import Foundation

/// Features that are built but held back from the current release.
public enum ReleaseFeatures {
    /// Pods are stored in each user's private CloudKit database, so invite
    /// codes cannot reach another account. Turn this on once pods use `CKShare`.
    public static let accountabilityPods = false

    /// Record types that may be missing from the Production schema because
    /// their feature has not shipped.
    static let unreleasedRecordTypes: Set<String> = accountabilityPods
        ? []
        : [AccountabilityPod.recordType, PodEncouragement.recordType]
}
