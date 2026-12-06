import SwiftUI

/// Page 2: why DualPane asks for Full Disk Access, how to grant it, and whether it has it now.
struct OnboardingFullDiskAccessPage: View {
    let model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingHeader(
                title: String(localized: "Full Disk Access", bundle: .module),
                subtitle: String(
                    localized: """
                    macOS hides some folders (Mail, Messages, Safari, other apps’ data, Time Machine) \
                    from apps until you allow it. A file manager needs to see them to list, copy and \
                    search everywhere. DualPane never sends your files anywhere.
                    """,
                    bundle: .module
                )
            )
            status
            VStack(alignment: .leading, spacing: 6) {
                step(1, String(localized: "Click Open System Settings.", bundle: .module))
                step(2, String(
                    localized: "Turn on DualPane in the list. If it isn’t there, click + and choose DualPane.",
                    bundle: .module
                ))
                step(3, String(localized: "Come back here. The status updates by itself.", bundle: .module))
            }
            HStack {
                Button(String(localized: "Open System Settings", bundle: .module)) {
                    model.openFullDiskAccessSettings()
                }
                .accessibilityHint(String(
                    localized: "Opens Privacy & Security, Full Disk Access",
                    bundle: .module
                ))
                Button(String(localized: "Check Again", bundle: .module)) {
                    Task { await model.refreshFullDiskAccess() }
                }
                .disabled(model.fullDiskAccess == .checking)
            }
            Text(String(
                localized: "You can skip this. Folders macOS protects will then show as empty or unreadable.",
                bundle: .module
            ))
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    private var status: some View {
        HStack(spacing: 8) {
            if model.fullDiskAccess == .checking {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            Text(statusText)
                .fontWeight(.medium)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        switch model.fullDiskAccess {
        case .checking: String(localized: "Checking…", bundle: .module)
        case .granted: String(localized: "Full Disk Access is on.", bundle: .module)
        case .denied: String(localized: "Full Disk Access is off.", bundle: .module)
        case .unknown: String(localized: "DualPane can’t tell whether Full Disk Access is on.", bundle: .module)
        }
    }

    private var symbol: String {
        switch model.fullDiskAccess {
        case .granted: "checkmark.circle.fill"
        case .denied: "exclamationmark.triangle.fill"
        case .checking, .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch model.fullDiskAccess {
        case .granted: .green
        case .denied: .orange
        case .checking, .unknown: .secondary
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // `verbatim:` shows the text as is; a plain literal would be looked up as a localization key.
            Text(verbatim: "\(number).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
