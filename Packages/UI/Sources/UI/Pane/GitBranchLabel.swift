import Features
import SwiftUI

/// The repository's branch in a pane's status bar, with commits ahead of / behind its upstream.
struct GitBranchLabel: View {
    let branch: GitBranchStatus

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.branch")
                .accessibilityHidden(true)
            Text(branch.displayName)
                .lineLimit(1)
                .truncationMode(.middle)
            if branch.ahead > 0 {
                Text(verbatim: "↑\(branch.ahead)")
            }
            if branch.behind > 0 {
                Text(verbatim: "↓\(branch.behind)")
            }
        }
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var helpText: String {
        guard let upstream = branch.upstream else { return branch.displayName }
        return "\(branch.displayName) → \(upstream)"
    }

    private var accessibilityText: String {
        var parts = [String(localized: "Git branch \(branch.displayName)", bundle: .module)]
        if branch.ahead > 0 {
            parts.append(String(localized: "\(branch.ahead) commits ahead", bundle: .module))
        }
        if branch.behind > 0 {
            parts.append(String(localized: "\(branch.behind) commits behind", bundle: .module))
        }
        return parts.joined(separator: ", ")
    }
}
