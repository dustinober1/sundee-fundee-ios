import SwiftUI

// MARK: - WorkoutSimulatorSheet

/// Interactive "What-If" Workout & Adaptation Simulator.
/// Allows lifters to test how energy shifts, simulated sleep/readiness, cycle phases,
/// and deload modes alter the workout's volume, intensity multipliers, and prescribed exercises.
@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct WorkoutSimulatorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var simulatedReadinessScore: Double = 80
    @State private var simulatedEnergy: EnergyLevel = .medium
    @State private var simulatedPhase: CyclePhase = .follicular
    @State private var isDeloadForced: Bool = false
    @State private var targetMinutes: Int = 45

    private var readinessState: ReadinessState {
        ReadinessState.from(score: Int(simulatedReadinessScore))
    }

    private var cycleMultiplier: Double {
        aiCyclePhaseMultiplier(simulatedPhase)
    }

    private var energyMultiplier: Double {
        switch simulatedEnergy {
        case .high: return 1.05
        case .medium: return 1.00
        case .low: return 0.90
        }
    }

    private var readinessMultiplier: Double {
        switch readinessState {
        case .ready: return 1.05
        case .maintain: return 1.00
        case .recover: return 0.85
        case .rest: return 0.60
        }
    }

    private var compositeLoadMultiplier: Double {
        if isDeloadForced {
            return 0.60
        }
        return cycleMultiplier * energyMultiplier * readinessMultiplier
    }

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppTheme.Spacing.lg) {
                    // Resulting multiplier summary card
                    ArtDecoCard {
                        VStack(spacing: AppTheme.Spacing.sm) {
                            Text("SIMULATED LOAD MULTIPLIER")
                                .font(AppTheme.Typography.labelSmall)
                                .tracking(2)
                                .foregroundColor(AppTheme.Accent.gold)

                            Text(String(format: "%.0f%%", compositeLoadMultiplier * 100))
                                .font(.system(size: 48, weight: .bold, design: .serif))
                                .foregroundColor(AppTheme.recoveryColor(for: Int(compositeLoadMultiplier * 80)))

                            Text(adaptationHeadline)
                                .font(AppTheme.Typography.bodyMedium)
                                .foregroundColor(AppTheme.Text.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // Interactive Controls
                    ArtDecoCard {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                            Text("What If Conditions")
                                .font(AppTheme.Typography.headlineMedium)
                                .foregroundColor(AppTheme.Text.primary)

                            // Readiness Slider
                            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                HStack {
                                    Text("Readiness Score:")
                                        .font(AppTheme.Typography.bodyMedium)
                                    Spacer()
                                    Text("\(Int(simulatedReadinessScore)) (\(readinessState.rawValue.capitalized))")
                                        .font(AppTheme.Typography.monoMedium)
                                        .foregroundColor(AppTheme.recoveryColor(for: Int(simulatedReadinessScore)))
                                }
                                Slider(value: $simulatedReadinessScore, in: 20...100, step: 5)
                                    .tint(AppTheme.recoveryColor(for: Int(simulatedReadinessScore)))
                            }

                            Divider()

                            // Energy Picker
                            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                Text("Subjective Energy")
                                    .font(AppTheme.Typography.bodyMedium)
                                Picker("Energy", selection: $simulatedEnergy) {
                                    Text("Low").tag(EnergyLevel.low)
                                    Text("Medium").tag(EnergyLevel.medium)
                                    Text("High").tag(EnergyLevel.high)
                                }
                                #if !os(watchOS)
                                .pickerStyle(.segmented)
                                #endif
                            }

                            Divider()

                            // Cycle Phase Picker
                            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                Text("Cycle Phase")
                                    .font(AppTheme.Typography.bodyMedium)
                                Picker("Phase", selection: $simulatedPhase) {
                                    Text("Menstrual").tag(CyclePhase.menstrual)
                                    Text("Follicular").tag(CyclePhase.follicular)
                                    Text("Ovulation").tag(CyclePhase.ovulation)
                                    Text("Luteal").tag(CyclePhase.luteal)
                                }
                                #if !os(watchOS)
                                .pickerStyle(.segmented)
                                #endif
                            }

                            Divider()

                            // Forced Deload Toggle
                            Toggle("Force Active Deload Session", isOn: $isDeloadForced)
                                .font(AppTheme.Typography.bodyMedium)
                                .tint(AppTheme.Accent.orange)
                        }
                    }

                    // Explanations Card
                    ArtDecoCard {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                            Text("Autoregulation Factors")
                                .font(AppTheme.Typography.headlineSmall)
                                .foregroundColor(AppTheme.Text.primary)

                            factorRow(label: "Cycle Phase Factor", value: String(format: "%.2fx", cycleMultiplier))
                            factorRow(label: "Readiness Multiplier", value: String(format: "%.2fx", readinessMultiplier))
                            factorRow(label: "Energy Level Factor", value: String(format: "%.2fx", energyMultiplier))
                            if isDeloadForced {
                                factorRow(label: "Deload Policy", value: "0.60x (Active Recovery)")
                            }
                        }
                    }
                }
                .padding(AppTheme.Spacing.lg)
            }
            .artDecoBackground()
            .navigationTitle("Workout Simulator")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private var adaptationHeadline: String {
        if isDeloadForced {
            return "Active recovery programming: lighter volume with mobility emphasis."
        }
        if compositeLoadMultiplier >= 1.05 {
            return "Optimal capacity: progressive overload and PR attempts recommended."
        } else if compositeLoadMultiplier >= 0.95 {
            return "Steady capacity: maintain prescribed volume and working weights."
        } else {
            return "Autoregulated reduction: weight trimmed to prioritize recovery."
        }
    }

    private func factorRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(AppTheme.Typography.bodySmall)
                .foregroundColor(AppTheme.Text.secondary)
            Spacer()
            Text(value)
                .font(AppTheme.Typography.monoMedium)
                .foregroundColor(AppTheme.Text.primary)
        }
    }
}
