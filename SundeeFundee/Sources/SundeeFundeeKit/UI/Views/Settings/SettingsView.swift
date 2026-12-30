import os.log
import SwiftUI

// MARK: - SettingsView
//
// App settings including profile, cycle tracking, and preferences.
// Matches the web app's settings feature.

private enum SettingsLinks {
    static let homepage = URL(string: "https://sundeefundee.com")!
    static let privacy = URL(string: "https://sundeefundee.com/privacy")!
    static let terms = URL(string: "https://sundeefundee.com/terms")!
}

private var appVersionString: String {
    let marketing = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    return build.isEmpty ? marketing : "\(marketing) (\(build))"
}

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct SettingsView: View {
    @StateObject private var viewModel = SettingsViewModel()
    @StateObject private var diagnostics = DiagnosticsService.shared
    @EnvironmentObject var authViewModel: AuthViewModel
    @State private var showingDeleteConfirmation = false

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section("Training") {
                    Picker("Weight Unit", selection: $viewModel.weightUnit) {
                        Text("Pounds (lbs)").tag(WeightUnit.lbs)
                        Text("Kilograms (kg)").tag(WeightUnit.kg)
                    }

                    Picker("Bar Weight", selection: $viewModel.barWeight) {
                        ForEach(SettingsViewModel.barWeightOptions(for: viewModel.weightUnit), id: \.self) { weight in
                            Text(SettingsViewModel.barWeightLabel(weight, unit: viewModel.weightUnit)).tag(weight)
                        }
                    }

                    Picker("Goal", selection: $viewModel.primaryGoal) {
                        Text("Strength").tag(PrimaryGoal.strength)
                        Text("Hypertrophy").tag(PrimaryGoal.hypertrophy)
                        Text("Endurance").tag(PrimaryGoal.endurance)
                        Text("Weight Loss").tag(PrimaryGoal.weightLoss)
                    }

                    Picker("Experience Level", selection: $viewModel.experienceLevel) {
                        Text(ExperienceLevel.beginner.displayName).tag(ExperienceLevel.beginner)
                        Text(ExperienceLevel.intermediate.displayName).tag(ExperienceLevel.intermediate)
                        Text(ExperienceLevel.advanced.displayName).tag(ExperienceLevel.advanced)
                    }

                    Picker("Default Equipment", selection: $viewModel.defaultEquipment) {
                        ForEach(EquipmentAccess.userSelectableDefaults, id: \.self) { equipment in
                            Text(equipment.displayName).tag(equipment)
                        }
                    }

                    if let selectedProfile = viewModel.selectedEquipmentProfile {
                        LabeledContent("Saved Profile") {
                            Text(selectedProfile.name)
                                .foregroundColor(AppTheme.Text.secondary)
                        }
                    }

                    Toggle("Audio Rest Chimes", isOn: $viewModel.isRestChimeEnabled)

                    #if canImport(UserNotifications)
                    NavigationLink {
                        WorkoutRemindersSettingsView()
                    } label: {
                        Label("Reminders", systemImage: "bell")
                    }
                    #endif
                }
                .onChange(of: viewModel.weightUnit) { _, newUnit in
                    // A bar's weight isn't the same number across units — 45 lbs
                    // isn't "45 kg" — so switching units resets to that unit's
                    // standard bar rather than carrying over a stale number.
                    viewModel.barWeight = SettingsViewModel.standardBarWeight(for: newUnit)
                    Task { await viewModel.saveSettings() }
                }
                .onChange(of: viewModel.barWeight) { _, _ in Task { await viewModel.saveSettings() } }
                .onChange(of: viewModel.primaryGoal) { _, _ in Task { await viewModel.saveSettings() } }
                .onChange(of: viewModel.experienceLevel) { _, _ in Task { await viewModel.saveSettings() } }
                .onChange(of: viewModel.defaultEquipment) { _, _ in Task { await viewModel.saveSettings() } }
                .onChange(of: viewModel.cycleTrackingEnabled) { _, _ in Task { await viewModel.saveSettings() } }
                .onChange(of: viewModel.isRestChimeEnabled) { _, _ in Task { await viewModel.saveSettings() } }
                .onChange(of: viewModel.isMenstrualWriteBackEnabled) { _, _ in Task { await viewModel.saveSettings() } }

                Section("Apple Health Sync") {
                    Toggle("Sync Periods to Apple Health", isOn: $viewModel.isMenstrualWriteBackEnabled)
                    Text("When enabled, period dates entered in Sundee Fundee are securely saved to Apple Health.")
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.secondary)
                }

                Section("Privacy") {
                    NavigationLink {
                        DataTrustCenterView()
                    } label: {
                        Label("Data Trust Center", systemImage: "shield.checkered")
                    }

                    #if canImport(UIKit)
                    NavigationLink {
                        SharePrivacyDefaultsView()
                    } label: {
                        Label("Share Defaults", systemImage: "hand.raised")
                    }
                    #endif

                    NavigationLink {
                        ExportView()
                    } label: {
                        Label("Export My Data", systemImage: "square.and.arrow.up")
                    }
                }
                
                Section("Help & Learning") {
                    Button {
                        viewModel.showingFeatureTour = true
                    } label: {
                        Label("Feature Tour", systemImage: "map")
                    }
                    .foregroundColor(AppTheme.Text.primary)
                    
                    Button {
                        viewModel.showingCycleEducation = true
                    } label: {
                        Label("Cycle Phase Guide", systemImage: "calendar.badge.clock")
                    }
                    .foregroundColor(AppTheme.Text.primary)
                }

                SupportDeveloperSection()

                // Diagnostics Section — only visible when there's something to surface
                if diagnostics.decodeFailureCount > 0 {
                    Section("Diagnostics") {
                        HStack(spacing: AppTheme.Spacing.sm) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundColor(AppTheme.Accent.orange)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(diagnostics.decodeFailureCount) record\(diagnostics.decodeFailureCount == 1 ? "" : "s") couldn't be loaded")
                                    .font(AppTheme.Typography.bodyMedium)
                                Text("Some of your history may be missing. Try signing out and back in.")
                                    .font(AppTheme.Typography.bodySmall)
                                    .foregroundColor(AppTheme.Text.secondary)
                            }
                        }
                    }
                }
                
                #if DEBUG
                // Debug Section - only visible in debug builds
                Section("Debug Tools") {
                    Button {
                        OnboardingResetHelper.resetFeatureTour()
                        authViewModel.needsFeatureTour = true
                    } label: {
                        Label("Reset Feature Tour", systemImage: "arrow.counterclockwise")
                    }
                    .foregroundColor(AppTheme.Text.primary)
                    
                    Button {
                        OnboardingResetHelper.resetOnboarding()
                        authViewModel.needsOnboarding = true
                        authViewModel.needsFeatureTour = false
                    } label: {
                        Label("Reset Onboarding", systemImage: "arrow.counterclockwise.circle")
                    }
                    .foregroundColor(AppTheme.Text.primary)
                    
                    Button {
                        OnboardingResetHelper.resetForTesting()
                        authViewModel.isAuthenticated = false
                        authViewModel.needsOnboarding = false
                        authViewModel.needsFeatureTour = false
                    } label: {
                        Label("Full Reset (Sign Out)", systemImage: "trash.circle")
                    }
                    .foregroundColor(AppTheme.Semantic.error)
                }
                #endif

                Section("Account") {
                    if let userName = authViewModel.userName {
                        HStack {
                            Image(systemName: "person.circle.fill")
                                .font(.system(.title))
                                .foregroundColor(AppTheme.Accent.gold)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                Text(userName)
                                    .font(AppTheme.Typography.headlineMedium)
                                    .foregroundColor(AppTheme.Text.primary)

                                if let email = authViewModel.userEmail {
                                    Text(email)
                                        .font(AppTheme.Typography.bodySmall)
                                        .foregroundColor(AppTheme.Text.secondary)
                                }
                            }

                            Spacer()
                        }
                        .padding(.vertical, AppTheme.Spacing.xs)
                    }

                    Text("Sundee Fundee is a fitness tool, not a medical device. It is not a substitute for professional medical advice, diagnosis, or treatment. Consult your doctor before starting any exercise program.")
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.secondary)
                        .padding(.vertical, AppTheme.Spacing.xs)

                    NavigationLink {
                        WhatsNewView()
                    } label: {
                        Label("What's New", systemImage: "sparkles")
                    }

                    LabeledContent("Version") {
                        Text(appVersionString)
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Text.secondary)
                    }

                    Link("Website", destination: SettingsLinks.homepage)
                    Link("Privacy Policy", destination: SettingsLinks.privacy)
                    Link("Terms of Service", destination: SettingsLinks.terms)

                    if let stage = authViewModel.guestMigrationStage {
                        Label(stage.rawValue, systemImage: "arrow.triangle.2.circlepath")
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Text.secondary)
                    }
                    if let failure = authViewModel.guestMigrationFailure {
                        Text("Guest recovery stopped: \(failure.stage.rawValue)"
                             + (failure.category.map { " — \($0)" } ?? ""))
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Semantic.error)
                    }
                    if authViewModel.canRetryGuestMigration {
                        Button("Retry Guest Data Recovery") {
                            Task { await authViewModel.retryGuestMigration() }
                        }
                        .foregroundColor(AppTheme.Text.primary)
                        .accessibilityHint("Verify and finish copying to the original Apple account without removing recovery data")
                    }
                    if let result = authViewModel.guestMigrationResult {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                            Text("Guest data verified: \(result.totalCount) records")
                                .font(AppTheme.Typography.bodySmall)
                            ForEach(result.recordsMigratedByType.keys.sorted(), id: \.self) { id in
                                let name = RecordLifecycleRegistry.descriptors.first { $0.id == id }?.displayName
                                    ?? RecordLifecycleRegistry.localSurfaces.first { $0.id == id }?.name
                                    ?? id
                                Text("\(name): \(result.recordsMigratedByType[id, default: 0])")
                                    .font(AppTheme.Typography.bodySmall)
                            }
                            if result.presencesMigrated > 0 {
                                Text("Local daily presence: \(result.presencesMigrated)")
                                    .font(AppTheme.Typography.bodySmall)
                            }
                        }
                        .foregroundColor(AppTheme.Text.secondary)
                    }

                    if authViewModel.isGuest {
                        Button {
                            Task {
                                await authViewModel.signInWithApple()
                            }
                        } label: {
                            Label("Sign in with Apple", systemImage: "apple.logo")
                        }
                        .disabled(authViewModel.isLoading)
                        .foregroundColor(AppTheme.Text.primary)
                        .accessibilityHint(
                            "Sign in and copy your guest workouts to your Apple account"
                        )
                    } else {
                        Button("Sign Out") {
                            authViewModel.signOut()
                        }
                        .foregroundColor(AppTheme.Text.primary)
                        .disabled(authViewModel.isLoading)
                        .accessibilityHint("Sign out of your account")
                    }

                    Button("Delete All Data & Account") {
                        showingDeleteConfirmation = true
                    }
                    .foregroundColor(AppTheme.Semantic.error)
                    .disabled(authViewModel.isLoading)
                    .accessibilityHint("Permanently delete all data. This cannot be undone.")
                }
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .sheet(isPresented: $viewModel.showingFeatureTour) {
                FeatureTourView {
                    viewModel.showingFeatureTour = false
                }
            }
            .sheet(isPresented: $viewModel.showingCycleEducation) {
                CyclePhaseEducationView()
            }
            .confirmationDialog(
                "Delete Account?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete Everything", role: .destructive) {
                    Task {
                        await authViewModel.deleteAccount()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete all your workouts, benchmarks, and settings. This action cannot be undone.")
            }
            .alert("Settings problem", isPresented: Binding(
                get: {
                    authViewModel.errorMessage != nil
                        || viewModel.errorMessage != nil
                },
                set: {
                    if !$0 {
                        authViewModel.errorMessage = nil
                        viewModel.errorMessage = nil
                    }
                }
            )) {
                Button("OK") {
                    authViewModel.errorMessage = nil
                    viewModel.errorMessage = nil
                }
            } message: {
                Text(
                    authViewModel.errorMessage
                        ?? viewModel.errorMessage
                        ?? ""
                )
            }
        }
    }
}

// MARK: - Enums

public enum ExperienceLevel: String, Codable, Sendable {
    case beginner
    case intermediate
    case advanced

    public var displayName: String {
        switch self {
        case .beginner: return "Beginner"
        case .intermediate: return "Intermediate"
        case .advanced: return "Advanced"
        }
    }

    public var shortDescription: String {
        switch self {
        case .beginner: return "New to lifting, or returning after a long break"
        case .intermediate: return "Consistent training for 6+ months"
        case .advanced: return "Years of structured training experience"
        }
    }
}

public enum PrimaryGoal: String, Codable, Sendable {
    case strength
    case hypertrophy
    case endurance
    case weightLoss
}

// MARK: - UserSettings Model

struct UserSettingsRecord: Codable, Sendable {
    let id: String
    let cycleTrackingEnabled: Bool
    let weightUnit: String
    let experienceLevel: String
    let primaryGoal: String
    let defaultEquipmentRaw: String
    let barWeight: Double?
    let isMenstrualWriteBackEnabled: Bool?
    let isRestChimeEnabled: Bool?

    var defaultEquipment: EquipmentAccess {
        EquipmentAccess(rawValue: defaultEquipmentRaw) ?? .fullGym
    }

    var isMenstrualWriteBack: Bool {
        isMenstrualWriteBackEnabled ?? false
    }

    var isRestChime: Bool {
        isRestChimeEnabled ?? true
    }

    /// The bar weight to use for plate-math display: the user's saved value,
    /// or the standard bar for their weight unit when they haven't set one.
    var resolvedBarWeight: Double {
        if let barWeight { return barWeight }
        return weightUnit == WeightUnit.kg.rawValue ? 20 : 45
    }

    init(
        cycleTrackingEnabled: Bool,
        weightUnit: String,
        experienceLevel: String,
        primaryGoal: String,
        defaultEquipment: EquipmentAccess = .fullGym,
        barWeight: Double? = nil,
        isMenstrualWriteBackEnabled: Bool? = false,
        isRestChimeEnabled: Bool? = true
    ) {
        self.id = "user_settings"
        self.cycleTrackingEnabled = cycleTrackingEnabled
        self.weightUnit = weightUnit
        self.experienceLevel = experienceLevel
        self.primaryGoal = primaryGoal
        self.defaultEquipmentRaw = defaultEquipment.rawValue
        self.barWeight = barWeight
        self.isMenstrualWriteBackEnabled = isMenstrualWriteBackEnabled
        self.isRestChimeEnabled = isRestChimeEnabled
    }

    // CloudKit stores Bool as Int64. JSONDecoder expects Bool.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        if let boolVal = try? container.decode(Bool.self, forKey: .cycleTrackingEnabled) {
            cycleTrackingEnabled = boolVal
        } else {
            cycleTrackingEnabled = (try? container.decode(Int.self, forKey: .cycleTrackingEnabled)) != 0
        }
        weightUnit = try container.decode(String.self, forKey: .weightUnit)
        experienceLevel = try container.decode(String.self, forKey: .experienceLevel)
        primaryGoal = try container.decode(String.self, forKey: .primaryGoal)
        let rawEquipment = try container.decodeIfPresent(String.self, forKey: .defaultEquipmentRaw)
            ?? EquipmentAccess.fullGym.rawValue
        defaultEquipmentRaw = EquipmentAccess(rawValue: rawEquipment)?.rawValue
            ?? EquipmentAccess.fullGym.rawValue
        barWeight = try container.decodeIfPresent(Double.self, forKey: .barWeight)

        if let b = try? container.decodeIfPresent(Bool.self, forKey: .isMenstrualWriteBackEnabled) {
            isMenstrualWriteBackEnabled = b
        } else if let i = try? container.decodeIfPresent(Int.self, forKey: .isMenstrualWriteBackEnabled) {
            isMenstrualWriteBackEnabled = (i != 0)
        } else {
            isMenstrualWriteBackEnabled = false
        }

        if let b = try? container.decodeIfPresent(Bool.self, forKey: .isRestChimeEnabled) {
            isRestChimeEnabled = b
        } else if let i = try? container.decodeIfPresent(Int.self, forKey: .isRestChimeEnabled) {
            isRestChimeEnabled = (i != 0)
        } else {
            isRestChimeEnabled = true
        }
    }
}

// MARK: - SettingsViewModel

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
@MainActor
class SettingsViewModel: ObservableObject {
    @Published var isLoaded: Bool = false
    @Published var cycleTrackingEnabled: Bool = false
    @Published var weightUnit: WeightUnit = .lbs
    @Published var barWeight: Double = SettingsViewModel.standardBarWeight(for: .lbs)
    @Published var experienceLevel: ExperienceLevel = .beginner
    @Published var primaryGoal: PrimaryGoal = .strength
    @Published var defaultEquipment: EquipmentAccess = .fullGym
    @Published var isRestChimeEnabled: Bool = true
    @Published var isMenstrualWriteBackEnabled: Bool = false
    @Published var equipmentProfiles: [EquipmentProfile] = []
    @Published var isSaving: Bool = false
    @Published var errorMessage: String?
    @Published var showingFeatureTour: Bool = false
    @Published var showingCycleEducation: Bool = false

    private let dataClient: DataClientProtocol
    private let equipmentProfileService: EquipmentProfileService
    private var hasLoaded = false

    /// Holds the in-flight save task, if any. New writes cancel the pending one
    /// so only the latest state is committed. Prevents CloudKit "client oplock"
    /// conflicts from rapid toggles across multiple `.onChange` handlers.
    private var saveTask: Task<Void, Never>?

    var selectedEquipmentProfile: EquipmentProfile? {
        equipmentProfiles.first { $0.isDefault || $0.equipment == defaultEquipment }
    }

    /// Bars gyms actually stock, by unit — not a numeric range, since a bar's
    /// weight isn't a free choice.
    static func barWeightOptions(for unit: WeightUnit) -> [Double] {
        switch unit {
        case .lbs: return [45, 35, 15]
        case .kg: return [20, 15, 10]
        }
    }

    static func standardBarWeight(for unit: WeightUnit) -> Double {
        barWeightOptions(for: unit).first ?? 45
    }

    static func barWeightLabel(_ weight: Double, unit: WeightUnit) -> String {
        let unitLabel = unit == .kg ? "kg" : "lbs"
        let descriptor: String
        switch barWeightOptions(for: unit).firstIndex(of: weight) {
        case 0: descriptor = "Standard"
        case 1: descriptor = "Women's/Training"
        default: descriptor = "Technique"
        }
        let weightLabel = weight.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(weight))
            : String(weight)
        return "\(weightLabel) \(unitLabel) (\(descriptor))"
    }

    init(
        dataClient: DataClientProtocol = DataClientFactory.shared.client
    ) {
        self.dataClient = dataClient
        self.equipmentProfileService = EquipmentProfileService(dataClient: dataClient)
        Task {
            await loadSettings()
            await loadEquipmentProfiles()
        }
    }

    func loadSettings() async {
        guard !hasLoaded else { return }
        do {
            let records = try await dataClient.fetchAll(
                recordType: "UserSettings"
            ) as [UserSettingsRecord]

            if let settings = records.last {
                cycleTrackingEnabled = settings.cycleTrackingEnabled
                weightUnit = WeightUnit(rawValue: settings.weightUnit) ?? .lbs
                experienceLevel = ExperienceLevel(rawValue: settings.experienceLevel) ?? .beginner
                primaryGoal = PrimaryGoal(rawValue: settings.primaryGoal) ?? .strength
                defaultEquipment = settings.defaultEquipment
                barWeight = settings.resolvedBarWeight
                isMenstrualWriteBackEnabled = settings.isMenstrualWriteBack
                isRestChimeEnabled = settings.isRestChime
            }
            hasLoaded = true
            isLoaded = true
        } catch {
            // Log the raw error for debugging
            let logger = Logger(subsystem: "com.sundeefundee.app", category: "Settings")
            logger.error("Failed to load settings: \(error)")
            errorMessage = "We couldn't load your settings. Check your connection and try again."
            hasLoaded = true
            isLoaded = true
        }
    }

    func loadEquipmentProfiles() async {
        equipmentProfiles = await equipmentProfileService.loadProfiles()
    }

    func setDefaultEquipmentProfile(_ profile: EquipmentProfile) async {
        do {
            try await equipmentProfileService.setDefault(profileID: profile.id)
            equipmentProfiles = await equipmentProfileService.loadProfiles()
            defaultEquipment = profile.equipment
            await saveSettings()
        } catch {
            let logger = Logger(subsystem: "com.sundeefundee.app", category: "Settings")
            logger.error("Failed to update equipment profile: \(error)")
            errorMessage = "We couldn't update your equipment profile. Check your connection and try again."
        }
    }

    /// Schedules a save of the current settings. If another save is pending or
    /// in-flight, it is cancelled and superseded by this one. Ensures only the
    /// latest state is committed and prevents parallel saves from racing the
    /// server's changeTag.
    ///
    /// A 150ms coalescing window gives other `.onChange` handlers a chance to
    /// cancel this task before it hits the network — rapid sequential toggles
    /// (e.g. a user flipping through picker options) collapse to a single save.
    func saveSettings() async {
        guard hasLoaded else { return }

        // Cancel any in-flight save — the new one will use the latest @Published values.
        saveTask?.cancel()

        let task = Task { @MainActor [weak self] in
            guard let self else { return }

            // Coalescing window: if another onChange fires within 150ms,
            // it cancels this task before the actual save runs.
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }

            self.isSaving = true
            let record = UserSettingsRecord(
                cycleTrackingEnabled: self.cycleTrackingEnabled,
                weightUnit: self.weightUnit.rawValue,
                experienceLevel: self.experienceLevel.rawValue,
                primaryGoal: self.primaryGoal.rawValue,
                defaultEquipment: self.defaultEquipment,
                barWeight: self.barWeight,
                isMenstrualWriteBackEnabled: self.isMenstrualWriteBackEnabled,
                isRestChimeEnabled: self.isRestChimeEnabled
            )

            do {
                try await self.dataClient.save(record, recordType: "UserSettings")
            } catch {
                if !Task.isCancelled {
                    // Log the raw error for debugging
                    let logger = Logger(subsystem: "com.sundeefundee.app", category: "Settings")
                    logger.error("Failed to save settings: \(error)")
                    self.errorMessage = "We couldn't save your settings. Check your connection and try again."
                }
            }

            if !Task.isCancelled {
                self.isSaving = false
            }
        }
        saveTask = task
        await task.value
    }
}
