import MixerCore
import SwiftUI

/// Names the mix as it plays now and saves it as a profile, which can also switch on by itself when a
/// device connects or an app opens.
struct ProfileEditor: View {
    /// The saved profiles: typing one's name shows its settings, since saving replaces it.
    let profiles: [Profile]
    /// The devices and apps a profile can switch on for.
    let triggers: [ProfileTrigger]
    let onSave: (_ name: String, _ mutesOtherApps: Bool, _ trigger: ProfileTrigger?) -> Void
    let onCancel: () -> Void
    @State private var name = ""
    @State private var mutesOtherApps = false
    @State private var trigger: ProfileTrigger?
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Save the current mix")
                .font(.callout.weight(.semibold))
            TextField("Name, like Gaming or Meeting", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isNameFocused)
                .onSubmit(save)
            Toggle("Mute apps that are not in this mix", isOn: $mutesOtherApps)
                .toggleStyle(.checkbox)
            Picker("Switch on by itself", selection: $trigger) {
                Text("Never").tag(ProfileTrigger?.none)
                if !deviceTriggers.isEmpty {
                    Section("When a device connects") {
                        ForEach(deviceTriggers, id: \.self) { trigger in
                            Text(trigger.name).tag(ProfileTrigger?.some(trigger))
                        }
                    }
                }
                if !appTriggers.isEmpty {
                    Section("When an app opens") {
                        ForEach(appTriggers, id: \.self) { trigger in
                            Text(trigger.name).tag(ProfileTrigger?.some(trigger))
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
            }
        }
        .controlSize(.small)
        .padding(PanelMetrics.padding)
        .onAppear { isNameFocused = true }
        .onChange(of: trimmedName) { _, typed in
            guard let saved = profiles.first(where: { $0.name.localizedCaseInsensitiveCompare(typed) == .orderedSame })
            else { return }
            mutesOtherApps = saved.mutesOtherApps
            trigger = saved.trigger
        }
    }

    /// The listed devices and apps, plus a saved profile's own trigger when its device or app is not around.
    private var choices: [ProfileTrigger] {
        guard let trigger, !triggers.contains(trigger) else { return triggers }
        return triggers + [trigger]
    }

    private var deviceTriggers: [ProfileTrigger] {
        choices.filter {
            if case .deviceConnects = $0 { return true }
            return false
        }
    }

    private var appTriggers: [ProfileTrigger] {
        choices.filter {
            if case .appOpens = $0 { return true }
            return false
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        onSave(trimmedName, mutesOtherApps, trigger)
    }
}
