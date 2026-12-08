import SwiftUI
import YomiCore

/// Glassmorphic empty/error state view for chapters that could not load pages.
public struct ReaderEmptyStateView: View {
    public let chapterTitle: String
    public let errorMessage: String?
    public let isMangaDexSource: Bool
    public let hasNextChapter: Bool
    public let onRetry: () -> Void
    public let onNextChapter: () -> Void
    public let onSwitchSource: () -> Void
    public let onClose: () -> Void

    public init(
        chapterTitle: String,
        errorMessage: String?,
        isMangaDexSource: Bool,
        hasNextChapter: Bool = true,
        onRetry: @escaping () -> Void,
        onNextChapter: @escaping () -> Void,
        onSwitchSource: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.chapterTitle = chapterTitle
        self.errorMessage = errorMessage
        self.isMangaDexSource = isMangaDexSource
        self.hasNextChapter = hasNextChapter
        self.onRetry = onRetry
        self.onNextChapter = onNextChapter
        self.onSwitchSource = onSwitchSource
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(YomiTheme.accent.opacity(0.14))
                    .frame(width: 76, height: 76)

                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(YomiTheme.accentStrong)
            }

            VStack(spacing: 8) {
                Text("No Pages Available")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                Text(errorMessage ?? "The source did not return hosted pages for \(chapterTitle). It may be temporarily offline or restricted.")
                    .font(.subheadline)
                    .foregroundStyle(YomiTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 12)
            }

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button(action: onRetry) {
                        Label("Retry", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(YomiTheme.accent)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if isMangaDexSource {
                        Button(action: onSwitchSource) {
                            Label("Try MangaPill", systemImage: "arrow.triangle.swap")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(YomiTheme.success.opacity(0.85))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else if hasNextChapter {
                        Button(action: onNextChapter) {
                            Label("Next Chapter", systemImage: "forward.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Color.white.opacity(0.12))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isMangaDexSource && hasNextChapter {
                    Button(action: onNextChapter) {
                        Label("Skip to Next Chapter", systemImage: "forward.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(Color.white.opacity(0.10))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button("Close Reader", action: onClose)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(YomiTheme.textSecondary)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 6)
        }
        .padding(26)
        .glassCard(cornerRadius: 24, strokeColor: Color.white.opacity(0.12))
        .padding(.horizontal, 24)
    }
}

/// Minimal glassmorphic HUD loading indicator with an escape hatch so users are never trapped.
public struct ReaderLoadingStateView: View {
    public let chapterTitle: String
    public let onClose: (() -> Void)?

    public init(chapterTitle: String, onClose: (() -> Void)? = nil) {
        self.chapterTitle = chapterTitle
        self.onClose = onClose
    }

    public var body: some View {
        ZStack {
            VStack(spacing: 14) {
                ProgressView()
                    .tint(YomiTheme.accentStrong)
                    .scaleEffect(1.15)

                Text("Loading \(chapterTitle)...")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(YomiTheme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
            )
            .padding(.horizontal, 32)

            if let onClose {
                VStack {
                    HStack {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close reader")
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    Spacer()
                }
            }
        }
    }
}
