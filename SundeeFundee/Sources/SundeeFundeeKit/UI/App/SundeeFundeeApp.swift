import StoreKit
import SwiftUI

// MARK: - SundeeFundeeApp
//
// Main app entry point for Sundee Fundee.
// Sets up the tab-based navigation and applies the Art Deco theme.
//
// This file should be placed in an Xcode project's main app target.

// NOTE: @main entry point is in the Xcode app project (SundeeFundeeApp/SundeeFundee/App.swift).
// This file provides the reusable views that the app wraps.

// MARK: - MainTabView

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct MainTabView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
#if !os(watchOS)
    @Environment(\.requestReview) private var requestReview
#endif
    @Environment(\.openURL) private var openURL
    @StateObject private var cyclePhaseCache = CyclePhaseCache()
    @StateObject private var sharkWeekMonitor = SharkWeekMonitor()
    @StateObject private var inviteChallengeViewModel = ChallengesViewModel()
    @State private var pendingChallengeInvite: ChallengeInvitePayload?
    @State private var challengeTemplateFromInvite: ChallengeShareTemplate?

    public init() {}

    public var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView()
                .tabItem {
                    Label("Today", systemImage: selectedTab == .today ? "sun.max.fill" : "sun.max")
                }
                .tag(Tab.today)
                .accessibilityHint("View today's training plan")

            TrainHubView()
                .tabItem {
                    Label("Train", systemImage: "figure.strengthtraining.traditional")
                }
                .tag(Tab.train)
                .accessibilityHint("Start workouts, view history, and browse programs")

            CycleTrackingView()
                .tabItem {
                    Label("Cycle", systemImage: selectedTab == .cycle ? "moon.circle.fill" : "moon.circle")
                }
                .tag(Tab.cycle)
                .accessibilityHint("Track cycle, pain, and recovery")

            ProgressHubView()
                .tabItem {
                    Label("Progress", systemImage: "chart.xyaxis.line")
                }
                .tag(Tab.progress)
                .accessibilityHint("View maxes, analytics, benchmarks, challenges, and data export")
        }
        .tint(AppTheme.Accent.gold)
        #if !os(watchOS)
        .tabViewStyle(.sidebarAdaptable)
        #endif
        .overlay(alignment: .bottom) {
            if sharkWeekMonitor.isSharkWeek && !cyclePhaseCache.isGymPrivacyEnabled && cyclePhaseCache.showSharkWeekBanner {
                SharkWeekBanner(
                    terminologyStyle: cyclePhaseCache.terminologyStyle
                )                    {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            cyclePhaseCache.dismissSharkWeekBanner()
                            sharkWeekMonitor.sync(with: cyclePhaseCache)
                        }
                    }
                .padding(.bottom, 54)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: sharkWeekMonitor.isSharkWeek)
        .environmentObject(cyclePhaseCache)
        .environmentObject(sharkWeekMonitor)
        .task {
            await cyclePhaseCache.refreshIfNeeded()
            sharkWeekMonitor.sync(with: cyclePhaseCache)
        }
        .onReceive(NotificationCenter.default.publisher(for: .cycleDataUpdated)) { _ in
            // Optimistic state is already set by the caller (e.g. CycleSettingsView).
            // .onChange(of: cyclePhaseCache.isSharkWeek) propagates to sharkWeekMonitor.
            // Delay the server-side refresh so CloudKit has time to index.
            Task {
                try? await Task.sleep(for: .seconds(2))
                await cyclePhaseCache.refresh()
                sharkWeekMonitor.sync(with: cyclePhaseCache)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .workoutCompleted)) { _ in
            selectedTab = .train
        }
        .onReceive(NotificationCenter.default.publisher(for: .appReviewPromptRequested)) { _ in
#if !os(watchOS)
            requestReview()
#endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .challengeInviteOpened)) { notification in
            guard let code = notification.object as? String else { return }
            // Challenges live in the Progress hub; land the user nearby so the
            // created challenge is where they expect it.
            selectedTab = .progress
            pendingChallengeInvite = ChallengeInvitePayload(code: code)
        }
        .sheet(item: $pendingChallengeInvite) { payload in
            JoinChallengeView(prefilledCode: payload.code) { template in
                pendingChallengeInvite = nil
                challengeTemplateFromInvite = template
            }
        }
        .sheet(item: $challengeTemplateFromInvite) { template in
            CreateChallengeView(viewModel: inviteChallengeViewModel, template: template)
        }
        .onReceive(NotificationCenter.default.publisher(for: .startWorkoutFromIntent)) { _ in
            selectedTab = .train
        }
        .onReceive(NotificationCenter.default.publisher(for: .workoutReminderOpened)) { notification in
            if let route = notification.object as? String, route == "workouts" {
                selectedTab = .train
            } else {
                selectedTab = .today
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .deepLinkRouteOpened)) { notification in
            guard let route = notification.object as? DeepLinkRoute else { return }
            selectedTab = route.targetTab
        }
        .onChange(of: cyclePhaseCache.isSharkWeek) { _, newValue in
            sharkWeekMonitor.isSharkWeek = newValue
        }
    }

    @State private var selectedTab: Tab = .today
}

// MARK: - Tab Enum

// MARK: - Notifications

extension Notification.Name {
    public static let aiWorkoutStarted = Notification.Name("aiWorkoutStarted")
    public static let workoutCompleted = Notification.Name("workoutCompleted")
    public static let appReviewPromptRequested = Notification.Name("appReviewPromptRequested")
    public static let workoutReminderOpened = Notification.Name("workoutReminderOpened")
    public static let cycleDataUpdated = Notification.Name("cycleDataUpdated")
    public static let deepLinkRouteOpened = Notification.Name("deepLinkRouteOpened")
    public static let challengeInviteOpened = Notification.Name("challengeInviteOpened")
    public static let dailyCheckInCompleted = Notification.Name("dailyCheckInCompleted")
    public static let intentionalRecoveryCompleted = Notification.Name("intentionalRecoveryCompleted")
}

public enum Tab: String {
    case today
    case train
    case cycle
    case progress
}

/// Identifiable wrapper so an incoming invite code can drive `.sheet(item:)`.
public struct ChallengeInvitePayload: Identifiable, Equatable {
    public let id = UUID()
    public let code: String

    public init(code: String) {
        self.code = code
    }
}

// MARK: - AuthView Placeholder

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct AuthView: View {
    public init() {}
    @EnvironmentObject var authViewModel: AuthViewModel

    public var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: AppTheme.Spacing.md) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(.largeTitle))
                    .foregroundColor(AppTheme.Accent.gold)
                    .accessibilityHidden(true)

                Text("Sundee Fundee")
                    .font(AppTheme.Typography.displayLarge)
                    .foregroundColor(AppTheme.Text.primary)

                Text("Cycle-Aware Strength Training")
                    .font(AppTheme.Typography.bodyMedium)
                    .foregroundColor(AppTheme.Text.secondary)
            }

            Spacer()

            VStack(spacing: AppTheme.Spacing.lg) {
                if let notice = authViewModel.accountDeletionNotice {
                    Text(notice.message)
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button(action: {
                    Task {
                        await authViewModel.signInWithApple()
                    }
                }) {
                    HStack(spacing: AppTheme.Spacing.sm) {
                        Image(systemName: "applelogo")
                            .font(.headline)
                        Text("Sign in with Apple")
                            .font(AppTheme.Typography.labelLarge)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppTheme.Spacing.lg)
                    .background(AppTheme.Background.navy)
                    .cornerRadius(AppTheme.CornerRadius.large)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Sign in using your Apple ID")

                Button(action: {
                    authViewModel.continueAsGuest()
                }) {
                    Text("Continue as Guest")
                        .font(AppTheme.Typography.labelMedium)
                        .foregroundColor(AppTheme.Text.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Use the app without an account")

                if let error = authViewModel.errorMessage {
                    Text(error)
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Semantic.error)
                }
            }
            .padding(.bottom, AppTheme.Spacing.xxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, AppTheme.Spacing.xxl)
        .artDecoBackground()
    }
}

// MARK: - ThemeViewModel

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
@MainActor
public class ThemeViewModel: ObservableObject {
    public init() {}

    public func applyTheme() {
        // Configure any global theme settings here
        // For example, custom navigation bar appearance
    }
}
