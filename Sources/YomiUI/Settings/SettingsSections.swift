import SwiftUI
import YomiCore
import YomiReader

/// Appearance and Reader settings sections extracted from `SettingsView` to keep files <380L.
struct SettingsAppearanceAndReaderSections: View {
    @Binding var libraryLayout: String
    @Binding var viewer: MangaViewer
    @Binding var tapZone: TapZoneLayout
    @Binding var isAutocropEnabled: Bool
    @Binding var isInvertColorsEnabled: Bool
    @Binding var readerBrightness: Double

    var body: some View {
        Group {
            appearanceSection
            readerSection
        }
    }

    private var appearanceSection: some View {
        SettingsGroup("Appearance") {
            SettingsInfoRow(icon: "moon.fill", tint: YomiTheme.accentStrong, title: "Theme", value: "OLED Black")
            divider
            HStack(spacing: 12) {
                SettingsIcon("paintpalette.fill", tint: YomiTheme.accentStrong)
                Text("Accent")
                    .font(YomiFont.body)
                    .foregroundStyle(YomiTheme.textPrimary)
                Spacer()
                Circle().fill(YomiTheme.accent).frame(width: 16, height: 16)
            }
            .padding(.vertical, 10)
            divider
            Picker(selection: $libraryLayout) {
                Text("Grid").tag("grid")
                Text("List").tag("list")
            } label: {
                HStack(spacing: 12) {
                    SettingsIcon("square.grid.2x2.fill", tint: YomiTheme.unreadBadge)
                    Text("Library Layout")
                        .font(YomiFont.body)
                        .foregroundStyle(YomiTheme.textPrimary)
                }
            }
            .pickerStyle(.menu)
            .tint(YomiTheme.accentStrong)
            .padding(.vertical, 2)
        }
    }

    private var readerSection: some View {
        SettingsGroup("Reader Engine") {
            Picker(selection: $viewer) {
                ForEach(MangaViewer.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                HStack(spacing: 12) {
                    SettingsIcon("book.pages.fill", tint: YomiTheme.unreadBadge)
                    Text("Default Reading Mode")
                        .font(YomiFont.body)
                        .foregroundStyle(YomiTheme.textPrimary)
                }
            }
            .pickerStyle(.menu)
            .tint(YomiTheme.accentStrong)
            .padding(.vertical, 2)
            divider
            Picker(selection: $tapZone) {
                ForEach(TapZoneLayout.allCases, id: \.self) { layout in
                    Text(layout.title).tag(layout)
                }
            } label: {
                HStack(spacing: 12) {
                    SettingsIcon("hand.tap.fill", tint: YomiTheme.warning)
                    Text("Tap Navigation")
                        .font(YomiFont.body)
                        .foregroundStyle(YomiTheme.textPrimary)
                }
            }
            .pickerStyle(.menu)
            .tint(YomiTheme.accentStrong)
            .padding(.vertical, 2)
            divider
            SettingsToggleRow(icon: "crop", tint: YomiTheme.success, title: "Autocrop Page Borders", isOn: $isAutocropEnabled)
            divider
            SettingsToggleRow(icon: "circle.righthalf.filled", tint: YomiTheme.accentStrong, title: "Invert Colors (Dark Mode Pages)", isOn: $isInvertColorsEnabled)
            divider
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    SettingsIcon("sun.max.fill", tint: YomiTheme.warning)
                    Text("Reader Brightness")
                        .font(YomiFont.body)
                        .foregroundStyle(YomiTheme.textPrimary)
                    Spacer()
                    Text("\(Int(readerBrightness * 100))%")
                        .font(YomiFont.number)
                        .foregroundStyle(YomiTheme.textSecondary)
                }
                Slider(value: $readerBrightness, in: 0.1...1.0)
                    .tint(YomiTheme.accent)
                    .padding(.leading, 38)
            }
            .padding(.vertical, 6)
        }
    }

    private var divider: some View {
        Rectangle().fill(YomiTheme.border).frame(height: 0.5)
    }
}
