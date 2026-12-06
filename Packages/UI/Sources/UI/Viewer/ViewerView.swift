import Features
import SwiftUI

/// Content of a viewer/editor window: a bar with mode, wrapping, encoding and paging, then the
/// text, hex dump or image. Keyboard shortcuts are handled by the window (``ViewerWindowController``).
struct ViewerView: View {
    @Bindable var model: ViewerModel

    var body: some View {
        VStack(spacing: 0) {
            ViewerBar(model: model)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let reason = model.readOnlyReason {
                Divider()
                Label(reason, systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 480, minHeight: 300)
    }

    @ViewBuilder
    private var content: some View {
        if let message = model.errorMessage {
            ContentUnavailableView(
                String(localized: "Can’t show this file", bundle: .module),
                systemImage: "exclamationmark.triangle",
                description: Text(message)
            )
        } else if model.mode == .image {
            if let image = model.image {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                        .accessibilityLabel(Text(model.name))
                }
            } else {
                ProgressView()
            }
        } else {
            ViewerTextView(
                model: model,
                wrapsLines: model.wrapsLines && model.mode == .text,
                isEditable: model.isEditable
            )
            .overlay(alignment: .top) {
                if model.isLoading {
                    ProgressView().controlSize(.small).padding(8)
                }
            }
        }
    }
}

/// The bar above the content.
private struct ViewerBar: View {
    @Bindable var model: ViewerModel

    var body: some View {
        HStack(spacing: 12) {
            Picker(String(localized: "Mode", bundle: .module), selection: Binding(
                get: { model.mode },
                set: { mode in Task { await model.show(mode) } }
            )) {
                ForEach(model.availableModes, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.isDirty)
            .help(String(localized: "Text ⌘1, Hex ⌘2, Image ⌘3", bundle: .module))

            Toggle(String(localized: "Wrap Lines", bundle: .module), isOn: $model.wrapsLines)
                .toggleStyle(.checkbox)
                .disabled(model.mode != .text)
                .help(String(localized: "Wrap long lines (⌥Z)", bundle: .module))

            if model.mode == .text {
                encodingMenu
                if model.isEditable {
                    languageMenu
                }
            }
            Spacer()
            if model.isPaged {
                pager
            }
            Text(status)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private var encodingMenu: some View {
        Menu(model.encoding?.encoding.displayName ?? "UTF-8") {
            ForEach(TextEncoding.allCases, id: \.self) { encoding in
                Button(encoding.displayName) { Task { await model.reinterpret(as: encoding) } }
            }
        }
        .fixedSize()
        .disabled(model.isDirty)
        .help(String(localized: "Read the file in another encoding", bundle: .module))
        .accessibilityLabel(String(localized: "Encoding", bundle: .module))
    }

    private var languageMenu: some View {
        Menu(model.language?.displayName ?? String(localized: "Plain Text", bundle: .module)) {
            Button(String(localized: "Plain Text", bundle: .module)) { model.language = nil }
            Divider()
            ForEach(SyntaxLanguage.allCases, id: \.self) { language in
                Button(language.displayName) { model.language = language }
            }
        }
        .fixedSize()
        .accessibilityLabel(String(localized: "Syntax colouring", bundle: .module))
    }

    private var pager: some View {
        HStack(spacing: 4) {
            Button { Task { await model.previousPage() } } label: { Image(systemName: "chevron.up") }
                .disabled((model.window?.lowerBound ?? 0) == 0)
                .help(String(localized: "Previous part of the file (⌥⌘↑)", bundle: .module))
                .accessibilityLabel(String(localized: "Previous part", bundle: .module))
            Button { Task { await model.nextPage() } } label: { Image(systemName: "chevron.down") }
                .disabled((model.window?.upperBound ?? 0) >= (model.file?.size ?? 0))
                .help(String(localized: "Next part of the file (⌥⌘↓)", bundle: .module))
                .accessibilityLabel(String(localized: "Next part", bundle: .module))
        }
        .buttonStyle(.borderless)
    }

    private var status: String {
        var parts: [String] = []
        if let window = model.window, let size = model.file?.size, size > 0 {
            // A formatted percentage keeps a literal "%" out of the localisation key.
            let percent = (Double(window.upperBound) / Double(size)).formatted(.percent.precision(.fractionLength(0)))
            parts.append(String(localized: "\(percent) of file", bundle: .module))
        }
        if model.mode == .text, let lineEnding = model.document?.lineEnding {
            parts.append(lineEnding.displayName)
        }
        if let size = model.file?.size {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }
}

extension ViewerModel.Mode {
    /// The label in the mode picker.
    var title: String {
        switch self {
        case .text: String(localized: "Text", bundle: .module)
        case .hex: String(localized: "Hex", bundle: .module)
        case .image: String(localized: "Image", bundle: .module)
        }
    }
}
