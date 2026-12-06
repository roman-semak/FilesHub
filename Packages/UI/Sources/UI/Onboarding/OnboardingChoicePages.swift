import SwiftUI

/// Page 3: Total Commander or Finder-like keys.
struct OnboardingKeyboardPage: View {
    let model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingHeader(
                title: String(localized: "Keyboard Style", bundle: .module),
                subtitle: String(
                    localized: "Pick the keys you already know. You can change this later in Settings.",
                    bundle: .module
                )
            )
            HStack(alignment: .top, spacing: 12) {
                OnboardingChoiceCard(
                    symbol: "keyboard",
                    title: String(localized: "Total Commander", bundle: .module),
                    detail: String(
                        localized: "F3 view, F5 copy, F6 move, F7 new folder, F8 delete. Tab switches panes.",
                        bundle: .module
                    ),
                    isSelected: model.keymapChoice == .totalCommander
                ) { model.select(OnboardingKeymapChoice.totalCommander) }
                OnboardingChoiceCard(
                    symbol: "macwindow",
                    title: String(localized: "Finder-like", bundle: .module),
                    detail: String(
                        localized: "Mac keys first: ⌘↓ opens, ⌘⌫ moves to the Trash, ⌘C and ⌘V copy and paste.",
                        bundle: .module
                    ),
                    isSelected: model.keymapChoice == .finderLike
                ) { model.select(OnboardingKeymapChoice.finderLike) }
            }
        }
    }
}

/// Page 4: System, Light or Dark.
struct OnboardingThemePage: View {
    let model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingHeader(
                title: String(localized: "Appearance", bundle: .module),
                subtitle: String(
                    localized: "Choose how DualPane looks. Settings ▸ Appearance has more themes.",
                    bundle: .module
                )
            )
            HStack(alignment: .top, spacing: 12) {
                ForEach(OnboardingThemeChoice.allCases, id: \.self) { choice in
                    OnboardingChoiceCard(
                        symbol: Self.symbol(choice),
                        title: Self.title(choice),
                        detail: nil,
                        isSelected: model.themeChoice == choice
                    ) { model.select(choice) }
                }
            }
        }
    }

    static func title(_ choice: OnboardingThemeChoice) -> String {
        switch choice {
        case .system: String(localized: "Follow System", bundle: .module)
        case .light: String(localized: "Light", bundle: .module)
        case .dark: String(localized: "Dark", bundle: .module)
        }
    }

    static func symbol(_ choice: OnboardingThemeChoice) -> String {
        switch choice {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

/// A large selectable option: a button (so Tab and Space reach it) that looks like a card.
struct OnboardingChoiceCard: View {
    let symbol: String
    let title: String
    let detail: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            // Without a shape the empty parts of the card wouldn't take clicks.
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        // VoiceOver says "selected" like for a radio button.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
