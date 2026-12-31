import HIDBugCore
import SwiftUI

public struct HUDRootView: View {
    @ObservedObject var viewModel: HUDViewModel
    @Environment(\.colorScheme) private var systemColorScheme

    public init(viewModel: HUDViewModel) {
        self.viewModel = viewModel
    }

    private var resolvedScheme: ColorScheme {
        switch viewModel.settings.appearanceMode {
        case .system: return systemColorScheme
        case .dark: return .dark
        case .light: return .light
        }
    }

    private var preferredScheme: ColorScheme? {
        switch viewModel.settings.appearanceMode {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    public var body: some View {
        let palette = ThemePalette(
            colorScheme: resolvedScheme,
            preset: viewModel.settings.accentPreset,
            customHex: viewModel.settings.customAccentHex
        )

        ZStack {
            switch viewModel.mode {
            case .compact:
                CompactPillView(viewModel: viewModel, palette: palette)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            case .agenda:
                ExpandedAgendaView(viewModel: viewModel, palette: palette)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            case .settings:
                SettingsView(viewModel: viewModel, palette: palette)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: viewModel.mode)
        .preferredColorScheme(preferredScheme)
        .tint(palette.accent)
    }
}
