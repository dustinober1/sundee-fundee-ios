import SwiftUI

// MARK: - RestBreathingPhase

public enum RestBreathingPhase: String, Sendable {
    case inhale = "Inhale"
    case hold = "Hold"
    case exhale = "Exhale"

    public var instruction: String {
        switch self {
        case .inhale: return "Breathe in deeply (4s)"
        case .hold: return "Hold your breath (7s)"
        case .exhale: return "Release slowly (8s)"
        }
    }
}

// MARK: - RestTimerOverlayView

/// Full-screen interactive rest timer overlay featuring an Art Deco progress ring,
/// next set overview, and optional 4-7-8 parasympathetic breathing pacer with haptic guidance.
@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct RestTimerOverlayView: View {
    @ObservedObject var viewModel: ActiveWorkoutSessionViewModel
    let onDismiss: () -> Void

    @State private var breathingModeEnabled: Bool = false
    @State private var breathingTimerSeconds: Int = 0
    @State private var breathingPhase: RestBreathingPhase = .inhale

    public init(viewModel: ActiveWorkoutSessionViewModel, onDismiss: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onDismiss = onDismiss
    }

    private var progress: Double {
        guard viewModel.restTargetDuration > 0 else { return 0 }
        let elapsed = viewModel.restTargetDuration - viewModel.restTimeRemaining
        return min(1.0, max(0.0, elapsed / viewModel.restTargetDuration))
    }

    private var timeRemainingFormatted: String {
        let seconds = Int(max(0, ceil(viewModel.restTimeRemaining)))
        let minutes = seconds / 60
        let remainingSeconds = seconds % 60
        return String(format: "%d:%02d", minutes, remainingSeconds)
    }

    public var body: some View {
        ZStack {
            AppTheme.Background.navy
                .ignoresSafeArea()

            VStack(spacing: AppTheme.Spacing.xl) {
                // Top controls bar
                HStack {
                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.title3.bold())
                            .foregroundColor(AppTheme.Text.cream)
                            .padding(AppTheme.Spacing.sm)
                    }
                    .accessibilityLabel("Minimize rest timer")

                    Spacer()

                    Button {
                        breathingModeEnabled.toggle()
                        if breathingModeEnabled {
                            HapticFeedback.medium()
                        }
                    } label: {
                        HStack(spacing: AppTheme.Spacing.xs) {
                            Image(systemName: breathingModeEnabled ? "lungs.fill" : "lungs")
                            Text(breathingModeEnabled ? "Breathing Mode" : "4-7-8 Breathing")
                                .font(AppTheme.Typography.labelSmall)
                        }
                        .foregroundColor(breathingModeEnabled ? AppTheme.Recovery.green : AppTheme.Accent.gold)
                        .padding(.horizontal, AppTheme.Spacing.md)
                        .padding(.vertical, AppTheme.Spacing.xs)
                        .background(
                            Capsule()
                                .fill(AppTheme.Background.card.opacity(0.15))
                        )
                    }
                }
                .padding(.horizontal, AppTheme.Spacing.lg)

                Spacer()

                // Circular Progress Ring & Countdown / Breathing
                ZStack {
                    // Background track
                    Circle()
                        .stroke(AppTheme.Accent.gold.opacity(0.2), lineWidth: 12)
                        .frame(width: 240, height: 240)

                    // Active progress arc
                    Circle()
                        .trim(from: 0, to: CGFloat(progress))
                        .stroke(
                            breathingModeEnabled ? AppTheme.Recovery.green : AppTheme.Accent.gold,
                            style: StrokeStyle(lineWidth: 12, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 240, height: 240)
                        .animation(.linear(duration: 0.25), value: progress)

                    VStack(spacing: AppTheme.Spacing.xs) {
                        if breathingModeEnabled {
                            Text(breathingPhase.rawValue.uppercased())
                                .font(AppTheme.Typography.headlineMedium)
                                .foregroundColor(AppTheme.Recovery.green)
                                .tracking(3)

                            Text(timeRemainingFormatted)
                                .font(.system(size: 38, weight: .bold, design: .monospaced))
                                .foregroundColor(AppTheme.Text.cream)

                            Text(breathingPhase.instruction)
                                .font(AppTheme.Typography.bodySmall)
                                .foregroundColor(AppTheme.Text.cream.opacity(0.8))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, AppTheme.Spacing.md)
                        } else {
                            Text("REST")
                                .font(AppTheme.Typography.headlineSmall)
                                .tracking(4)
                                .foregroundColor(AppTheme.Accent.gold)

                            Text(timeRemainingFormatted)
                                .font(.system(size: 52, weight: .bold, design: .monospaced))
                                .foregroundColor(AppTheme.Text.cream)

                            if let reason = viewModel.restGuidanceReason {
                                Text(reason)
                                    .font(AppTheme.Typography.bodySmall)
                                    .foregroundColor(AppTheme.Text.cream.opacity(0.75))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .padding(.horizontal, AppTheme.Spacing.lg)
                            }
                        }
                    }
                }

                Spacer()

                // Upcoming set info
                if let nextSet = nextSetDetail {
                    VStack(spacing: AppTheme.Spacing.xs) {
                        Text("UP NEXT")
                            .font(AppTheme.Typography.labelSmall)
                            .tracking(2)
                            .foregroundColor(AppTheme.Accent.gold)

                        Text(nextSet)
                            .font(AppTheme.Typography.headlineLarge)
                            .foregroundColor(AppTheme.Text.cream)
                    }
                    .padding(.horizontal, AppTheme.Spacing.lg)
                }

                // Controls: +30s and Skip Rest
                HStack(spacing: AppTheme.Spacing.md) {
                    Button {
                        viewModel.addRest(seconds: 30)
                        HapticFeedback.light()
                    } label: {
                        Label("+30s", systemImage: "plus.circle")
                            .font(AppTheme.Typography.labelLarge)
                            .frame(maxWidth: .infinity)
                    }
                    .artDecoButton(style: .secondary)

                    Button {
                        viewModel.skipRest()
                        onDismiss()
                    } label: {
                        Label("Skip Rest", systemImage: "forward.fill")
                            .font(AppTheme.Typography.labelLarge)
                            .frame(maxWidth: .infinity)
                    }
                    .artDecoButton(style: .accent)
                }
                .padding(.horizontal, AppTheme.Spacing.xl)
                .padding(.bottom, AppTheme.Spacing.xl)
            }
        }
        .onReceive(Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()) { _ in
            guard breathingModeEnabled && viewModel.isResting else { return }
            updateBreathingPacer()
        }
        .onChange(of: viewModel.isResting) { _, isResting in
            if !isResting {
                onDismiss()
            }
        }
    }

    private var nextSetDetail: String? {
        guard let exercise = viewModel.currentExercise else { return nil }
        if viewModel.hasNextSet {
            let nextIndex = viewModel.currentSetIndex + 1
            if exercise.targetSets.indices.contains(nextIndex) {
                let set = exercise.targetSets[nextIndex]
                let weightStr = set.prescribedWeight > 0 ? " @ \(Int(set.prescribedWeight)) \(viewModel.weightUnit.rawValue)" : ""
                return "\(exercise.name) · Set \(nextIndex + 1) (\(set.reps) reps\(weightStr))"
            }
        } else if viewModel.hasNextExercise {
            let nextExIndex = viewModel.currentExerciseIndex + 1
            if viewModel.workout.exercises.indices.contains(nextExIndex) {
                let nextEx = viewModel.workout.exercises[nextExIndex]
                if let firstSet = nextEx.targetSets.first {
                    let weightStr = firstSet.prescribedWeight > 0 ? " @ \(Int(firstSet.prescribedWeight)) \(viewModel.weightUnit.rawValue)" : ""
                    return "\(nextEx.name) · Set 1 (\(firstSet.reps) reps\(weightStr))"
                }
            }
        }
        return nil
    }

    private func updateBreathingPacer() {
        breathingTimerSeconds = (breathingTimerSeconds + 1) % 19 // 4 + 7 + 8 = 19 second cycle
        if breathingTimerSeconds < 4 {
            if breathingPhase != .inhale {
                breathingPhase = .inhale
                HapticFeedback.light()
            }
        } else if breathingTimerSeconds < 11 {
            if breathingPhase != .hold {
                breathingPhase = .hold
                HapticFeedback.medium()
            }
        } else {
            if breathingPhase != .exhale {
                breathingPhase = .exhale
                HapticFeedback.light()
            }
        }
    }
}
