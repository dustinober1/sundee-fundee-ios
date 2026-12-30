import SwiftUI

// MARK: - ArtDecoConfettiPiece

private struct ConfettiParticle: Identifiable {
    let id = UUID()
    let color: Color
    let size: CGSize
    let initialX: CGFloat
    let targetX: CGFloat
    let targetY: CGFloat
    let rotation: Double
    let delay: Double
    let duration: Double
}

// MARK: - ArtDecoCelebrationOverlay

/// Celebratory particle burst and banner for personal records and milestone achievements.
/// Styled strictly with Art Deco theme tokens (gold, orange, cream, navy) and zero external dependencies.
@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct ArtDecoCelebrationOverlay: View {
    let title: String
    let subtitle: String
    let onDismiss: () -> Void

    @State private var particles: [ConfettiParticle] = []
    @State private var isAnimating = false
    @State private var showCard = false

    public init(
        title: String = "NEW PERSONAL RECORD!",
        subtitle: String,
        onDismiss: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack {
            // Subtle dimmed background
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .onTapGesture {
                    dismissWithAnimation()
                }

            // Confetti particles
            GeometryReader { geo in
                ZStack {
                    ForEach(particles) { p in
                        Rectangle()
                            .fill(p.color)
                            .frame(width: p.size.width, height: p.size.height)
                            .rotationEffect(.degrees(isAnimating ? p.rotation : 0))
                            .offset(
                                x: isAnimating ? p.targetX : p.initialX,
                                y: isAnimating ? p.targetY : -40
                            )
                            .opacity(isAnimating ? 0.9 : 0)
                    }
                }
                .onAppear {
                    spawnParticles(in: geo.size)
                }
            }
            .ignoresSafeArea()

            // Art Deco Celebration Announcement Card
            if showCard {
                VStack(spacing: AppTheme.Spacing.md) {
                    HStack(spacing: AppTheme.Spacing.sm) {
                        Rectangle()
                            .fill(AppTheme.Accent.gold)
                            .frame(width: 32, height: 1.5)
                        Image(systemName: "crown.fill")
                            .font(.title2)
                            .foregroundColor(AppTheme.Accent.gold)
                        Rectangle()
                            .fill(AppTheme.Accent.gold)
                            .frame(width: 32, height: 1.5)
                    }

                    Text(title)
                        .font(AppTheme.Typography.headlineMedium)
                        .tracking(3)
                        .foregroundColor(AppTheme.Accent.gold)
                        .multilineTextAlignment(.center)

                    Text(subtitle)
                        .font(AppTheme.Typography.displayMedium)
                        .foregroundColor(AppTheme.Text.cream)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, AppTheme.Spacing.md)

                    Button {
                        dismissWithAnimation()
                    } label: {
                        Text("Keep Crushing It")
                            .font(AppTheme.Typography.labelLarge)
                            .frame(maxWidth: .infinity)
                    }
                    .artDecoButton(style: .secondary)
                    .padding(.top, AppTheme.Spacing.sm)
                }
                .padding(AppTheme.Spacing.xl)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.CornerRadius.large)
                        .fill(AppTheme.Background.navy)
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.CornerRadius.large)
                                .stroke(AppTheme.Accent.gold, lineWidth: 1.5)
                        )
                        .shadow(color: AppTheme.Accent.gold.opacity(0.35), radius: 16, x: 0, y: 4)
                )
                .padding(.horizontal, AppTheme.Spacing.xxl)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) {
                showCard = true
            }
        }
    }

    private func spawnParticles(in size: CGSize) {
        let palette: [Color] = [
            AppTheme.Accent.gold,
            AppTheme.Accent.orange,
            AppTheme.Background.brandCream,
            AppTheme.Recovery.green
        ]

        var newParticles: [ConfettiParticle] = []
        let count = 45

        for _ in 0..<count {
            let startX = CGFloat.random(in: 20...(max(40, size.width - 20)))
            let endX = startX + CGFloat.random(in: -120...120)
            let endY = size.height * CGFloat.random(in: 0.35...0.95)
            let color = palette.randomElement() ?? AppTheme.Accent.gold
            let width = CGFloat.random(in: 6...12)
            let height = CGFloat.random(in: 4...10)
            let rotation = Double.random(in: 180...720)
            let delay = Double.random(in: 0.0...0.25)
            let duration = Double.random(in: 1.2...2.2)

            newParticles.append(
                ConfettiParticle(
                    color: color,
                    size: CGSize(width: width, height: height),
                    initialX: startX,
                    targetX: endX,
                    targetY: endY,
                    rotation: rotation,
                    delay: delay,
                    duration: duration
                )
            )
        }

        particles = newParticles
        withAnimation(.easeOut(duration: 1.8)) {
            isAnimating = true
        }
    }

    private func dismissWithAnimation() {
        withAnimation(.easeOut(duration: 0.25)) {
            showCard = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            onDismiss()
        }
    }
}
