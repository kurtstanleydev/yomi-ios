import SwiftUI

// MARK: - Shared Formatters

/// Cached formatters avoiding per-row allocation overhead during 120 FPS list scrolling.
@MainActor
public enum YomiFormatters {
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static let byteCountFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    public static func relativeDate(from date: Date, relativeTo now: Date = Date()) -> String {
        relativeDateFormatter.localizedString(for: date, relativeTo: now)
    }

    public static func byteCount(_ bytes: Int64) -> String {
        byteCountFormatter.string(fromByteCount: bytes)
    }
}

// MARK: - Button Styles

public struct YomiPrimaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(YomiFont.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(YomiTheme.accent)
            .clipShape(RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous))
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct YomiSecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(YomiFont.caption.weight(.semibold))
            .foregroundStyle(YomiTheme.textPrimary)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .background(YomiTheme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous)
                    .stroke(YomiTheme.border, lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct YomiIconButtonStyle: ButtonStyle {
    public let size: CGFloat
    public let tint: Color

    public init(size: CGFloat = 36, tint: Color = YomiTheme.textPrimary) {
        self.size = size
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(YomiTheme.surface)
            .overlay(
                Circle().stroke(YomiTheme.border, lineWidth: 0.5)
            )
            .clipShape(Circle())
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
