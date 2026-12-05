import Foundation
import Operations
import SwiftUI

/// Toolbar button with the overall progress; click shows the operations list.
struct OperationsToolbarButton: View {
    let center: OperationsCenter
    @State private var isShowingList = false

    var body: some View {
        Button {
            isShowingList.toggle()
        } label: {
            if center.hasActiveOperations {
                if let fraction = center.overallFraction {
                    ProgressView(value: fraction).progressViewStyle(.circular).controlSize(.small)
                } else {
                    ProgressView().controlSize(.small)
                }
            } else {
                Image(systemName: "arrow.left.arrow.right.circle")
            }
        }
        .help(String(localized: "File Operations", bundle: .module))
        .accessibilityLabel(String(localized: "File Operations", bundle: .module))
        .popover(isPresented: $isShowingList, arrowEdge: .bottom) {
            OperationsListView(center: center)
        }
    }
}

/// Every operation of the window with progress and pause / cancel controls.
struct OperationsListView: View {
    let center: OperationsCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if center.items.isEmpty {
                Text(String(localized: "No file operations", bundle: .module))
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(center.items.reversed()) { item in
                            OperationRowView(item: item, center: center)
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: 360)
                Divider()
                HStack {
                    Spacer()
                    Button(String(localized: "Clear Finished", bundle: .module), action: center.clearFinished)
                        .disabled(!center.items.contains { !$0.isActive })
                }
                .padding(8)
            }
        }
        .frame(width: 380)
    }
}

/// One operation: title, progress bar, details and controls.
struct OperationRowView: View {
    let item: OperationItem
    let center: OperationsCenter

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                if item.isActive {
                    if let fraction = item.progress.fractionCompleted {
                        ProgressView(value: fraction)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                }
                Text(Self.details(of: item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if item.isActive {
                Button {
                    item.isPaused ? center.resume(item.id) : center.pause(item.id)
                } label: {
                    Image(systemName: item.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(item.isPaused
                    ? String(localized: "Resume", bundle: .module)
                    : String(localized: "Pause", bundle: .module))
                Button {
                    center.cancel(item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Cancel", bundle: .module))
            }
        }
    }

    /// "12 of 40 items — 3 MB of 10 MB, 1.2 MB/s" while running; the outcome once finished.
    static func details(of item: OperationItem) -> String {
        switch item.state {
        case .queued:
            return String(localized: "Waiting…", bundle: .module)
        case .paused:
            return String(localized: "Paused", bundle: .module)
        case let .completed(skipped):
            return skipped == 0
                ? String(localized: "Done", bundle: .module)
                : String(localized: "Done, \(skipped) skipped", bundle: .module)
        case .cancelled:
            return String(localized: "Cancelled", bundle: .module)
        case let .failed(error):
            return error.localizedDescription
        case .running:
            let progress = item.progress
            guard progress.phase == .running else {
                return String(localized: "Preparing… \(progress.totalItems) items", bundle: .module)
            }
            var text = String(
                localized: "\(progress.completedItems) of \(progress.totalItems) items",
                bundle: .module
            )
            if progress.totalBytes > 0 {
                let done = Self.bytes(progress.completedBytes)
                let total = Self.bytes(progress.totalBytes)
                text += " — " + String(localized: "\(done) of \(total)", bundle: .module)
            }
            if let speed = progress.bytesPerSecond, speed > 0 {
                text += ", " + String(localized: "\(Self.bytes(Int64(speed)))/s", bundle: .module)
            }
            return text
        }
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
