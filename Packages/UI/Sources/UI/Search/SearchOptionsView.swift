import Features
import SwiftUI

/// The filters of the search form, folded away by default.
struct SearchOptionsView: View {
    @Binding var form: SearchForm
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(String(localized: "Options", bundle: .module), isExpanded: $isExpanded) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Picker(String(localized: "Kind:", bundle: .module), selection: $form.kind) {
                        Text(String(localized: "Files and folders", bundle: .module)).tag(SearchFilters.Kind.any)
                        Text(String(localized: "Files only", bundle: .module)).tag(SearchFilters.Kind.files)
                        Text(String(localized: "Folders only", bundle: .module)).tag(SearchFilters.Kind.folders)
                    }
                    .fixedSize()
                    Picker(String(localized: "Modified:", bundle: .module), selection: $form.modifiedWithin) {
                        ForEach(SearchForm.ModifiedWithin.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                GridRow {
                    number(String(localized: "Min size (KB):", bundle: .module), $form.minSizeKB)
                    number(String(localized: "Max size (KB):", bundle: .module), $form.maxSizeKB)
                }
                GridRow {
                    number(String(localized: "Max depth:", bundle: .module), $form.maxDepth)
                    HStack {
                        Text(String(localized: "Skip text search above (MB):", bundle: .module))
                        TextField("", value: $form.maxContentSizeMB, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                            .accessibilityLabel(String(
                                localized: "Largest file for text search, in MB",
                                bundle: .module
                            ))
                    }
                }
                GridRow {
                    HStack {
                        Text(String(localized: "Exclude:", bundle: .module))
                        TextField(String(localized: "e.g. node_modules; *.o", bundle: .module), text: $form.excluded)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(String(localized: "Names to exclude", bundle: .module))
                    }
                    .gridCellColumns(2)
                }
                GridRow {
                    Toggle(String(localized: "Include hidden files", bundle: .module), isOn: $form.includesHidden)
                    Toggle(
                        String(localized: "Use Spotlight when available", bundle: .module),
                        isOn: $form.usesSpotlight
                    )
                }
            }
            .padding(.top, 4)
        }
    }

    private func number(_ title: String, _ value: Binding<Int?>) -> some View {
        HStack {
            Text(title)
            TextField(String(localized: "Any", bundle: .module), value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .accessibilityLabel(title)
        }
    }
}
