import SwiftUI
import SwiftData
import QuickLook

/// A column of the exported kids list. The raw values are saved: never change them.
enum KidField: String, CaseIterable, Identifiable {
    case firstName, lastName, birthDate, birthPlace, mother, motherPhone, father, fatherPhone

    var id: String { rawValue }

    static let storageKey = "kidsListFields"
    /// Phone numbers stay out until the coach asks for them.
    static let defaultValue = encode([.firstName, .lastName, .birthDate, .birthPlace, .mother, .father])

    static func encode(_ fields: Set<KidField>) -> String {
        allCases.filter(fields.contains).map(\.rawValue).joined(separator: ",")
    }

    static func decode(_ raw: String) -> Set<KidField> {
        Set(raw.split(separator: ",").compactMap { KidField(rawValue: String($0)) })
    }

    var title: LocalizedStringResource {
        switch self {
        case .firstName: "Name"
        case .lastName: "Surname"
        case .birthDate: "Date of Birth"
        case .birthPlace: "Place of Birth"
        case .mother: "Mother"
        case .motherPhone: "Mother’s Phone"
        case .father: "Father"
        case .fatherPhone: "Father’s Phone"
        }
    }

    /// How much of the page's width the column takes, next to the others.
    var weight: CGFloat {
        switch self {
        case .firstName: 100
        case .lastName: 100
        case .birthDate: 80
        case .birthPlace: 125
        case .mother, .father: 140
        case .motherPhone, .fatherPhone: 118
        }
    }
}

/// Which kids and which columns go in the exported list.
struct KidsList: Hashable {
    var kids: Set<PersistentIdentifier>
    var fields: Set<KidField>
}

/// Export List, from Kids: pick the kids, the fields and the language, then preview and share the PDF.
struct ExportListSheet: View {
    @Query private var kids: [Kid]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    /// On the Mac these open as a panel over the window (Mac/MacShell.swift), which closes differently.
    @Environment(\.macClose) private var macClose
    private func close() { if let macClose { macClose() } else { dismiss() } }
    @AppStorage(ReportLanguage.storageKey) private var reportLanguage = ReportLanguage.automatic
    /// The fields are remembered. The kids aren't, so a new kid is never left out by an old choice.
    @AppStorage(KidField.storageKey) private var fieldsRaw = KidField.defaultValue
    @State private var excluded: Set<PersistentIdentifier> = []
    @State private var url: URL?

    private var fields: Set<KidField> { KidField.decode(fieldsRaw) }

    private var sortedKids: [Kid] {
        kids.sorted { $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending }
    }

    private var chosen: [Kid] { kids.filter { !excluded.contains($0.persistentModelID) } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Fields") {
                    ForEach(KidField.allCases) { field in
                        CheckRow(isOn: fields.contains(field)) { toggle(field) } label: {
                            Text(field.title).foregroundStyle(.primary)
                        }
                    }
                }
                Section {
                    ForEach(sortedKids) { kid in
                        CheckRow(isOn: !excluded.contains(kid.persistentModelID)) { toggle(kid) } label: {
                            FlagBadge(code: kid.countryCode, size: 28)
                            Text(kid.fullName).foregroundStyle(.primary)
                        }
                    }
                } header: {
                    HStack {
                        Text("Athletes")
                        Text(verbatim: "\(chosen.count)/\(kids.count)").monospacedDigit()
                        Spacer()
                        Button(excluded.isEmpty ? "Select None" : "Select All") {
                            excluded = excluded.isEmpty ? Set(kids.map(\.persistentModelID)) : []
                        }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                    }
                }
                Section {
                    Picker(selection: $reportLanguage) {
                        ForEach(ReportLanguage.allCases) { Text(verbatim: $0.name).tag($0) }
                    } label: {
                        Label("Report Language", systemImage: "globe")
                    }
                }
            }
            .navigationTitle("Export List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { close() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export") {
                        let list = KidsList(kids: Set(chosen.map(\.persistentModelID)), fields: fields)
                        url = Report.kids(list).makePDF(context: context, language: reportLanguage)
                    }
                    .disabled(chosen.isEmpty || fields.isEmpty)
                }
            }
            // Quick Look shows the PDF with the system share button; closing it comes back here to change something.
            .quickLookPreview($url)
        }
    }

    private func toggle(_ field: KidField) {
        fieldsRaw = KidField.encode(fields.symmetricDifference([field]))
    }

    private func toggle(_ kid: Kid) {
        excluded.formSymmetricDifference([kid.persistentModelID])
    }
}

/// A row ticked on and off by tapping anywhere on it.
private struct CheckRow<RowLabel: View>: View {
    let isOn: Bool
    let toggle: () -> Void
    @ViewBuilder let label: RowLabel

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.tertiary))
                label
                Spacer()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
