import SwiftUI

/// The settings window: the few switches that would only crowd the panel, and the built-in extension's tabs
/// after them when it has any.
struct SettingsView: View {
    static let width: CGFloat = 460

    let model: MixerModel
    let updater: Updater
    let onShowWelcome: () -> Void

    var body: some View {
        let tabs = model.extensionSettingsTabs
        if tabs.isEmpty {
            general
        } else {
            TabView {
                general
                    .tabItem { Label("General", systemImage: "gearshape") }
                ForEach(tabs) { tab in
                    tab.content
                        .frame(width: Self.width)
                        .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                }
            }
        }
    }

    private var general: some View {
        Form {
            GeneralSettings(onShowWelcome: onShowWelcome)
            ShortcutSettings(extraRows: model.extensionShortcutRows)
            VolumeKeysSettings(volumeKeys: model.volumeKeys)
            OutputSettings(model: model)
            IgnoredAppsSettings(model: model)
            AppearanceSettings()
            UpdateSettings(updater: updater, onCopyDiagnostics: model.copyDiagnostics)
            // Where an extension is built in it speaks for itself.
            if !model.hasBuiltInExtension {
                ProTeaserSettings()
            }
        }
        .formStyle(.grouped)
        .frame(width: Self.width)
    }
}
