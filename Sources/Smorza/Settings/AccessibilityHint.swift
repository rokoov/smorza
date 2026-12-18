import AppKit
import SwiftUI

/// Shown while the volume keys are on but macOS has not allowed the app to catch them yet.
struct AccessibilityHint: View {
    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )

    let volumeKeys: VolumeKeys

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Needs Accessibility to catch the keys.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Privacy Settings") {
                    volumeKeys.askAgain()
                    if let url = Self.settingsURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            // After an update the list can show the switch on for the older build while this one goes without (#42).
            Text(
                """
                If Smorza is already on in the list, remove it with − and turn it on again. macOS sometimes keeps \
                the old permission after an update.
                """
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
