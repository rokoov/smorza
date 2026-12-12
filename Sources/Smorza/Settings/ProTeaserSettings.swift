import AppKit
import SwiftUI

/// What Smorza Pro adds, with a link to the website. Only a build without Smorza Pro shows it: a release has it built
/// in, with a tab of its own. Nothing in the free app depends on it.
struct ProTeaserSettings: View {
    private static let url = URL(string: "https://smorza.app/#pro")

    var body: some View {
        Section {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Smorza Pro: $3.99, one time")
                        .font(.headline)
                    Text(
                        "The Smorza Ring, an equalizer for each app, boost, auto-ducking and profiles. Smorza from smorza.app has it built in, with a free 3-day trial."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Learn More") {
                    if let url = Self.url {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}
