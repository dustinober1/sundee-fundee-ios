import SwiftUI

// MARK: - OnboardingView
//
// Minimal onboarding flow shown after first sign-in.

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct OnboardingView: View {
    @StateObject private var viewModel = OnboardingViewModel()
    @State private var showingCycleEducation = false
    @State private var showingCalibrationSheet = false
    let onComplete: () -> Void
    let onStartFirstWorkout: ((Workout) -> Void)?

    public init(
        onComplete: @escaping () -> Void,
        onStartFirstWorkout: ((Workout) -> Void)? = nil
    ) {
        self.onComplete = onComplete
        self.onStartFirstWorkout = onStartFirstWorkout
    }

    public var body: some View {
        VStack(spacing: 0) {
            progressBar

            TabView(selection: $viewModel.currentStep) {
                welcomeStep.tag(0)
                minimalistPreferencesStep.tag(1)
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif
            .animation(.easeInOut(duration: 0.3), value: viewModel.currentStep)
            .accessibilityLabel("Onboarding step \(viewModel.currentStep + 1)")

            navigationButtons
        }
        .artDecoBackground()
        .sheet(isPresented: $showingCycleEducation) {
            CyclePhaseEducationView()
        }
        .sheet(isPresented: $showingCalibrationSheet) {
            StartingWeightCalibrationSheet(
                suggestions: viewModel.startingWeightSuggestions(),
                onApplyAll: {
                    viewModel.hasCustomCalibratedWeights = true
                },
                onSkip: {
                    // Keep default starter weights
                }
            )
        }
        .task {
            await viewModel.trackOnboardingStarted()
        }
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(AppTheme.Accent.goldLight)
                    .frame(height: 4)

                Rectangle()
                    .fill(AppTheme.Accent.gold)
                    .frame(
                        width: geometry.size.width * CGFloat(viewModel.currentStep + 1) / CGFloat(viewModel.totalSteps),
                        height: 4
                    )
            }
        }
        .frame(height: 4)
        .accessibilityLabel("Step \(viewModel.currentStep + 1) of \(viewModel.totalSteps)")
        .accessibilityValue("\(viewModel.currentStep + 1)")
    }

    private var welcomeStep: some View {
        VStack(spacing: AppTheme.Spacing.xl) {
            Spacer()

            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(.largeTitle))
                .foregroundColor(AppTheme.Accent.gold)
                .accessibilityHidden(true)

            Text("Welcome to\nSundee Fundee")
                .font(AppTheme.Typography.displayLarge)
                .foregroundColor(AppTheme.Text.primary)
                .multilineTextAlignment(.center)

            Text("Cycle-aware strength training\npersonalized for your body")
                .font(AppTheme.Typography.bodyMedium)
                .foregroundColor(AppTheme.Text.secondary)
                .multilineTextAlignment(.center)

            Text("Guest mode stays local. Sign in with Apple uses iCloud sync. Health access is optional, and the app still works if you decline.")
                .font(AppTheme.Typography.bodySmall)
                .foregroundColor(AppTheme.Text.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppTheme.Spacing.xl)

            Spacer()

            Text("Sundee Fundee is a fitness tool, not a medical device. It is not a substitute for professional medical advice, diagnosis, or treatment. Consult your doctor before starting any exercise program.")
                .font(AppTheme.Typography.bodySmall)
                .foregroundColor(AppTheme.Text.secondary.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppTheme.Spacing.xl)
        }
        .padding(AppTheme.Spacing.xl)
    }

    private var minimalistPreferencesStep: some View {
        VStack(spacing: AppTheme.Spacing.xl) {
            Spacer()

            Text("Your Preferences")
                .font(AppTheme.Typography.displaySmall)
                .foregroundColor(AppTheme.Text.primary)

            Text("Choose the defaults that shape your training.")
                .font(AppTheme.Typography.bodyMedium)
                .foregroundColor(AppTheme.Text.secondary)

            VStack(spacing: AppTheme.Spacing.lg) {
                ArtDecoCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                        Text("Goal")
                            .font(AppTheme.Typography.headlineMedium)
                            .foregroundColor(AppTheme.Text.primary)

                        goalPickerButton(.strength, "Strength", "scalemass")
                        goalPickerButton(.hypertrophy, "Muscle Growth", "figure.arms.open")
                        goalPickerButton(.endurance, "Endurance", "flame")
                        goalPickerButton(.weightLoss, "Weight Loss", "bolt.heart")
                    }
                }

                ArtDecoCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        Text("Experience Level")
                            .font(AppTheme.Typography.headlineMedium)
                            .foregroundColor(AppTheme.Text.primary)

                        Picker("Experience Level", selection: $viewModel.experienceLevel) {
                            Text(ExperienceLevel.beginner.displayName).tag(ExperienceLevel.beginner)
                            Text(ExperienceLevel.intermediate.displayName).tag(ExperienceLevel.intermediate)
                            Text(ExperienceLevel.advanced.displayName).tag(ExperienceLevel.advanced)
                        }
                        #if !os(watchOS)
                        .pickerStyle(.menu)
                        #endif

                        Text(viewModel.experienceLevel.shortDescription)
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Text.secondary)
                    }
                }

                ArtDecoCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        Text("Weight Unit")
                            .font(AppTheme.Typography.headlineMedium)
                            .foregroundColor(AppTheme.Text.primary)

                        Picker("Weight Unit", selection: $viewModel.weightUnit) {
                            Text("Pounds (lbs)").tag(WeightUnit.lbs)
                            Text("Kilograms (kg)").tag(WeightUnit.kg)
                        }
                        #if !os(watchOS)
                        .pickerStyle(.segmented)
                        #endif
                    }
                }

                ArtDecoCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        HStack {
                            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                Text("Cycle Tracking")
                                    .font(AppTheme.Typography.headlineMedium)
                                    .foregroundColor(AppTheme.Text.primary)

                                Text("Adapt workouts to your menstrual cycle phases")
                                    .font(AppTheme.Typography.bodySmall)
                                    .foregroundColor(AppTheme.Text.secondary)
                            }

                            Spacer()

                            Toggle("", isOn: $viewModel.cycleTrackingEnabled)
                                .labelsHidden()
                                .accessibilityLabel("Enable cycle tracking")
                        }
                        
                        Button {
                            showingCycleEducation = true
                        } label: {
                            HStack {
                                Image(systemName: "info.circle")
                                    .font(.caption)
                                Text("Learn how this works")
                                    .font(AppTheme.Typography.bodySmall)
                            }
                            .foregroundColor(AppTheme.Accent.gold)
                        }
                    }
                }

                ArtDecoCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        Text("Default Equipment")
                            .font(AppTheme.Typography.headlineMedium)
                            .foregroundColor(AppTheme.Text.primary)

                        Picker("Default Equipment", selection: $viewModel.defaultEquipment) {
                            ForEach(EquipmentAccess.userSelectableDefaults, id: \.self) { equipment in
                                Text(equipment.displayName).tag(equipment)
                            }
                        }
                        #if !os(watchOS)
                        .pickerStyle(.menu)
                        #endif

                        Text(viewModel.defaultEquipment.shortDescription)
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Text.secondary)
                    }
                }

                ArtDecoCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        HStack {
                            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                Text("Starting Weights")
                                    .font(AppTheme.Typography.headlineMedium)
                                    .foregroundColor(AppTheme.Text.primary)

                                Text(viewModel.hasCustomCalibratedWeights ? "Calibrated for your goals & experience" : "Personalize starting weights before workout")
                                    .font(AppTheme.Typography.bodySmall)
                                    .foregroundColor(AppTheme.Text.secondary)
                            }

                            Spacer()

                            Button(viewModel.hasCustomCalibratedWeights ? "Adjust" : "Calibrate") {
                                showingCalibrationSheet = true
                            }
                            .artDecoButton(style: viewModel.hasCustomCalibratedWeights ? .secondary : .accent)
                        }
                    }
                }

                Text("You can connect Health, cycle setup, reminders, and photo sharing when they become useful.")
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Text.secondary)
                    .multilineTextAlignment(.center)

                progressivePromptRow(
                    title: "Connect Health when ready",
                    message: "Health access is optional. Sundee Fundee keeps working from your logged workouts and check-ins.",
                    systemImage: "heart.text.square"
                )
            }

            Spacer()
        }
        .padding(AppTheme.Spacing.xl)
    }

    private func goalPickerButton(_ goal: PrimaryGoal, _ title: String, _ icon: String) -> some View {
        let isSelected = viewModel.primaryGoal == goal
        return Button {
            viewModel.primaryGoal = goal
        } label: {
            HStack(spacing: AppTheme.Spacing.md) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(isSelected ? AppTheme.Accent.gold : AppTheme.Text.secondary)
                    .frame(width: 32)

                Text(title)
                    .font(AppTheme.Typography.bodyMedium)
                    .foregroundColor(AppTheme.Text.primary)

                Spacer()

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isSelected ? AppTheme.Accent.gold : AppTheme.Text.secondary.opacity(0.3))
            }
            .padding(AppTheme.Spacing.md)
            .background(isSelected ? AppTheme.Accent.goldLight : AppTheme.Background.card)
            .cornerRadius(AppTheme.CornerRadius.medium)
        }
        .buttonStyle(.plain)
    }

    private func progressivePromptRow(title: String, message: String, systemImage: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Text(title)
                    .font(AppTheme.Typography.headlineSmall)
                Text(message)
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Text.secondary)
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundColor(AppTheme.Accent.gold)
        }
    }

    private var navigationButtons: some View {
        HStack(spacing: AppTheme.Spacing.lg) {
            if viewModel.currentStep > 0 {
                Button("Back") {
                    viewModel.currentStep = max(viewModel.currentStep - 1, 0)
                }
                .artDecoButton(style: .ghost)
                .accessibilityLabel("Go back")
            }

            Spacer()

            if viewModel.currentStep < viewModel.totalSteps - 1 {
                Button("Next") {
                    viewModel.currentStep = min(viewModel.currentStep + 1, viewModel.totalSteps - 1)
                }
                .artDecoButton(style: .primary)
                .accessibilityLabel("Next step")
            } else {
                VStack(alignment: .trailing, spacing: AppTheme.Spacing.sm) {
                    Button("Start First Workout") {
                        Task {
                            await viewModel.completeOnboarding()
                            let workout = viewModel.buildStarterWorkout()
                            await viewModel.trackFirstWorkoutStarted()
                            onStartFirstWorkout?(workout)
                        }
                    }
                    .artDecoButton(style: .accent)
                    .accessibilityHint("Complete onboarding and start your first workout")

                    Button("Not now - go to dashboard") {
                        Task {
                            await viewModel.completeOnboarding()
                            onComplete()
                        }
                    }
                    .artDecoButton(style: .ghost)
                }
            }
        }
        .padding(AppTheme.Spacing.lg)
    }
}

// MARK: - OnboardingViewModel

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
@MainActor
class OnboardingViewModel: ObservableObject {
    @Published var currentStep: Int = 0
    @Published var experienceLevel: ExperienceLevel = .beginner
    @Published var primaryGoal: PrimaryGoal = .strength
    @Published var weightUnit: WeightUnit = .lbs
    @Published var cycleTrackingEnabled: Bool = false
    @Published var defaultEquipment: EquipmentAccess = .fullGym
    @Published var hasCustomCalibratedWeights: Bool = false
    let totalSteps = 2

    private let dataClient: DataClientProtocol

    init(dataClient: DataClientProtocol = DataClientFactory.shared.client) {
        self.dataClient = dataClient
    }

    func startingWeightSuggestions() -> [StartingWeightSuggestion] {
        let starter = buildBaseStarterWorkout()
        return StartingWeightCalibrationService.suggestions(
            for: starter,
            maxRecords: [],
            experienceLevel: experienceLevel,
            unit: weightUnit
        )
    }

    private func buildBaseStarterWorkout() -> Workout {
        StarterWorkoutBuilder.build(
            context: StarterWorkoutContext(
                experienceLevel: experienceLevel,
                primaryGoal: primaryGoal,
                weightUnit: weightUnit,
                cycleTrackingEnabled: cycleTrackingEnabled,
                defaultEquipment: defaultEquipment
            )
        )
    }

    func completeOnboarding() async {
        _ = KeychainHelper.save(key: "onboarding_complete", value: "true")

        let settings = UserSettingsRecord(
            cycleTrackingEnabled: cycleTrackingEnabled,
            weightUnit: weightUnit.rawValue,
            experienceLevel: experienceLevel.rawValue,
            primaryGoal: primaryGoal.rawValue,
            defaultEquipment: defaultEquipment
        )
        do {
            try await dataClient.save(settings, recordType: "UserSettings")
        } catch {
            // Best effort during onboarding.
        }

        await GrowthAnalyticsService(dataClient: dataClient).track(
            GrowthEventName.onboardingCompleted,
            source: "onboarding"
        )
    }

    func buildStarterWorkout() -> Workout {
        var workout = buildBaseStarterWorkout()
        guard hasCustomCalibratedWeights else { return workout }

        let suggestions = startingWeightSuggestions()
        for exerciseIndex in workout.exercises.indices {
            let exerciseName = workout.exercises[exerciseIndex].name
            guard let suggestion = suggestions.first(where: {
                $0.exerciseName.compare(exerciseName, options: [.caseInsensitive]) == .orderedSame
            }),
            let suggestedWeight = suggestion.suggestedWeight else { continue }

            for setIndex in workout.exercises[exerciseIndex].targetSets.indices {
                workout.exercises[exerciseIndex].targetSets[setIndex].prescribedWeight = suggestedWeight
            }
        }
        return workout
    }

    func trackOnboardingStarted() async {
        await GrowthAnalyticsService(dataClient: dataClient).track(
            GrowthEventName.onboardingStarted,
            source: "onboarding"
        )
    }

    func trackFirstWorkoutStarted() async {
        await GrowthAnalyticsService(dataClient: dataClient).track(
            GrowthEventName.firstWorkoutStarted,
            source: "onboarding"
        )
    }
}
