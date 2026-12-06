import AppKit
import SwiftUI

/// The welcome window's content: the current page, a page indicator and Back / Continue buttons.
///
/// Keys: Return continues, Escape closes, ← and → page back and forward. Full Disk Access is
/// checked again whenever the app becomes active (the user grants it in System Settings).
public struct OnboardingView: View {
    /// A plain `let` is enough: `@Observable` models are tracked wherever their properties are read.
    let model: OnboardingModel
    /// Closes the window this view is in.
    @Environment(\.dismiss) private var dismiss

    /// Creates the view.
    public init(model: OnboardingModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            pageContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(28)
            Divider()
            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: 600, height: 460)
        .background { arrowKeys }
        // `.task` runs when the view appears and is cancelled when it goes away.
        .task { await model.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshFullDiskAccess() }
        }
        .onChange(of: model.isFinished) { _, finished in
            if finished {
                dismiss()
            }
        }
        // The red close button also counts as "done".
        .onDisappear {
            if !model.isFinished {
                model.finish()
            }
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch model.page {
        case .welcome: OnboardingWelcomePage()
        case .fullDiskAccess: OnboardingFullDiskAccessPage(model: model)
        case .keyboard: OnboardingKeyboardPage(model: model)
        case .theme: OnboardingThemePage(model: model)
        case .tour: OnboardingTourPage()
        }
    }

    private var footer: some View {
        HStack {
            pageIndicator
            Spacer()
            if !model.isLastPage {
                Button(String(localized: "Skip", bundle: .module)) { model.finish() }
                    .keyboardShortcut(.cancelAction)
            }
            if model.canGoBack {
                Button(String(localized: "Back", bundle: .module)) { model.goBack() }
            }
            Button(model.isLastPage
                ? String(localized: "Get Started", bundle: .module)
                : String(localized: "Continue", bundle: .module)) { model.goForward() }
                .keyboardShortcut(.defaultAction)
        }
        .background {
            // On the last page Escape still closes, though there is no Skip button.
            if model.isLastPage {
                hiddenButton(String(localized: "Close", bundle: .module), key: .escape) { model.finish() }
            }
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingPage.allCases, id: \.self) { page in
                Circle()
                    .fill(page == model.page ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
            }
        }
        // One element for VoiceOver instead of five dots.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(
            localized: "Page \(model.page.rawValue + 1) of \(OnboardingPage.allCases.count): \(model.page.title)",
            bundle: .module
        ))
    }

    /// ← / → page through. Invisible buttons are the SwiftUI way to bind window-wide key shortcuts.
    private var arrowKeys: some View {
        ZStack {
            hiddenButton(String(localized: "Previous Page", bundle: .module), key: .leftArrow) { model.goBack() }
            hiddenButton(String(localized: "Next Page", bundle: .module), key: .rightArrow) { model.goForward() }
        }
    }

    private func hiddenButton(_ title: String, key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .keyboardShortcut(key, modifiers: [])
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}
