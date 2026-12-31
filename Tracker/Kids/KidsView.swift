import SwiftUI
import SwiftData

struct KidsView: View {
    @Environment(\.modelContext) private var context
    @Query private var kids: [Kid]
    @State private var selected: Kid?
    @State private var newKid: Kid?
    @State private var search = ""
    @FocusState private var searching: Bool
    @AppStorage("kidSort") private var sort: KidSort = .name
    @State private var nationality: String?
    @State private var exporting = false

    private var results: [Kid] {
        sort.sorted(kids.filter { kid in
            (nationality == nil || kid.countryCode == nationality)
                && (search.isEmpty
                    || kid.fullName.localizedCaseInsensitiveContains(search)
                    || Country.name(kid.countryCode).localizedCaseInsensitiveContains(search))
        })
    }

    private var nationalities: [String] {
        Set(kids.map(\.countryCode)).sorted { Country.name($0) < Country.name($1) }
    }

    var body: some View {
        NavigationStack {
            List(results) { kid in
                Button { selected = kid } label: { KidRow(kid: kid) }
                    .tint(.primary)
                    .cardBackground()
            }
            .overlay {
                if kids.isEmpty {
                    ContentUnavailableView {
                        Label("Your Team Starts Here", systemImage: "figure.run")
                            .symbolEffect(.bounce, options: .repeat(2))
                    } description: {
                        Text("Add the first athlete. Payments, documents and birthdays follow from there.")
                    } actions: {
                        Button("Add Athlete", systemImage: "plus", action: add)
                            .popButton()
                    }
                } else if results.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("No Athletes from \(Country.name(nationality ?? ""))", systemImage: "flag")
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { if !kids.isEmpty { searchBar } }
            .sensoryFeedback(.selection, trigger: sort)
            .sensoryFeedback(.selection, trigger: nationality)
            .ambientBackground()
            .navigationTitle("Athletes")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { sortMenu }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Export List", systemImage: "doc.text") { exporting = true }
                        .disabled(kids.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Athlete", systemImage: "plus", action: add)
                        .popButton()
                }
            }
            .sheet(isPresented: $exporting) { ExportListSheet() }
            .sheet(item: $selected) { KidProfileSheet(kid: $0, isNew: false) }
            .sheet(item: $newKid) { KidProfileSheet(kid: $0, isNew: true) }
        }
    }

    /// Search at the bottom, above the tab bar, within reach of the thumb. iOS hides a screen's own bottom toolbar
    /// while the tab bar shows, so this is a glass field like the month switcher in Payments.
    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Name or country", text: $search)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !search.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { searching = true }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(KidSort.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
            Picker(selection: $nationality) {
                Text("All Nationalities").tag(String?.none)
                ForEach(nationalities, id: \.self) { code in
                    Text("\(Country.flag(code)) \(Country.name(code))").tag(Optional(code))
                }
            } label: {
                Label(nationality.map { "\(Country.flag($0)) \(Country.name($0))" } ?? "Nationality", systemImage: "flag")
            }
            .pickerStyle(.menu)
        } label: {
            Label("Sort and Filter", systemImage: nationality == nil
                  ? "line.3.horizontal.decrease"
                  : "line.3.horizontal.decrease.circle.fill")
        }
    }

    private func add() {
        let kid = Kid()
        context.insert(kid)
        newKid = kid
    }
}

struct KidRow: View {
    let kid: Kid

    var body: some View {
        HStack(spacing: 14) {
            FlagBadge(code: kid.countryCode)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(kid.fullName).font(.headline)
                    if kid.hasBirthday(inMonth: Month.key(.now)) {
                        Text("🎂").accessibilityLabel("Birthday this month")
                    }
                    if kid.birthDateUnknown {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Date of birth to be determined")
                    }
                }
                Text("\(kid.ageText) · \(Country.name(kid.countryCode))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
    }
}

struct FlagBadge: View {
    let code: String
    var size: CGFloat = 44

    var body: some View {
        Text(Country.flag(code))
            .font(.system(size: size * 0.6))
            .frame(width: size, height: size)
            .background(Country.tint(code), in: .circle)
            .accessibilityLabel(Country.name(code))
    }
}

// MARK: - Profile sheet

struct KidProfileSheet: View {
    @Bindable var kid: Kid
    let isNew: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    /// On the Mac these open as a panel over the window (Mac/MacShell.swift), which closes differently.
    @Environment(\.macClose) private var macClose
    private func close() { if let macClose { macClose() } else { dismiss() } }
    @State private var picker = DocumentPicker()
    @State private var askDelete = false
    @State private var deleteOnClose = false

    private var otherFiles: [StoredFile] {
        // Extra files, plus any certificate whose type is no longer tracked (so nothing disappears).
        (kid.files ?? []).filter { $0.kind == .other || ($0.kind.isCustom && !FileKind.certifications.contains($0.kind)) }
            .sorted { $0.addedAt < $1.addedAt }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        FlagBadge(code: kid.countryCode, size: 84)
                        Text(kid.fullName).font(.title2.bold())
                        if kid.birthDateUnknown {
                            Label("Date of birth TBD", systemImage: "exclamationmark.circle.fill")
                                .foregroundStyle(.orange)
                        } else if !isNew {
                            Text("\(kid.age) years old").foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section("Athlete") {
                    TextField("First Name", text: $kid.firstName)
                        .textContentType(.givenName)
                    TextField("Last Name", text: $kid.lastName)
                        .textContentType(.familyName)
                    CountryPicker(code: $kid.countryCode)
                    if !kid.birthDateUnknown {
                        DatePicker("Date of Birth",
                                   selection: Binding { kid.birthDate } set: { kid.birthDate = BirthDate.noon($0) },
                                   in: ...Date.now, displayedComponents: .date)
                    }
                    Toggle("Date of Birth TBD", isOn: $kid.birthDateUnknown.animation())
                    LabeledContent("Place of Birth") {
                        TextField("City", text: $kid.birthPlace)
                            .textContentType(.addressCity)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section("Allergies or Notes") {
                    TextField("Allergies, medication, anything to remember", text: $kid.notes, axis: .vertical)
                        .lineLimit(3...10)
                }

                Section("Parent 1 · Optional") {
                    ParentFields(role: $kid.parent1Role, firstName: $kid.parent1FirstName,
                                 lastName: $kid.parent1LastName, phone: $kid.parent1Phone)
                }

                Section("Parent 2 · Optional") {
                    ParentFields(role: $kid.parent2Role, firstName: $kid.parent2FirstName,
                                 lastName: $kid.parent2LastName, phone: $kid.parent2Phone)
                }

                Section {
                    DocumentSlotRow(kind: .idCopy, file: kid.file(.idCopy), picker: picker) {
                        if let file = kid.file(.idCopy) { context.delete(file) }
                    }
                    ForEach(otherFiles) { file in
                        OtherFileRow(file: file, picker: picker) { context.delete(file) }
                    }
                    DocumentAddMenu(kind: .other, picker: picker, title: "Add Other File")
                } header: {
                    Text("Documents")
                } footer: {
                    Text("The ID Copy is shared with the Certifications tab. Swipe a file to rename or delete it.")
                }

                if !isNew {
                    Section {
                        Button("Delete Athlete", role: .destructive) { askDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            // The phone keypad has no return key to close it.
            .scrollDismissesKeyboard(.immediately)
            .documentPicker(picker) { kind, name, data in
                context.storeFile(kind, name: name, data: data, kid: kid)
            }
            .navigationTitle(isNew ? "New Athlete" : "Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isNew {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) {
                            deleteOnClose = true
                            close()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) { close() }
                            .disabled(kid.firstName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) { close() }
                    }
                }
            }
            .confirmationDialog("Delete \(kid.fullName)?", isPresented: $askDelete, titleVisibility: .visible) {
                Button("Delete Athlete", role: .destructive) {
                    deleteOnClose = true
                    close()
                }
            } message: {
                Text("This also deletes their files and payment history.")
            }
        }
        .interactiveDismissDisabled(isNew)
        // Delete after the sheet is gone so no view reads a deleted model.
        .onDisappear {
            if deleteOnClose { context.delete(kid) }
        }
    }
}

/// A parent in the kid's profile, laid out like Contacts: the label on the left (Mom or Dad, tapped to change it),
/// the name and the phone number on the right.
private struct ParentFields: View {
    @Binding var role: String
    @Binding var firstName: String
    @Binding var lastName: String
    @Binding var phone: String
    @ScaledMetric private var labelWidth: CGFloat = 88

    private var parent: ParentRole? { ParentRole(rawValue: role) }

    var body: some View {
        row {
            roleMenu
        } field: {
            TextField("First Name", text: $firstName)
        }
        row {
            // The name's second line: same label as the one above.
            Color.clear.frame(height: 1).accessibilityHidden(true)
        } field: {
            TextField("Last Name", text: $lastName)
        }
        row {
            Text("Phone").foregroundStyle(.secondary).accessibilityHidden(true)
        } field: {
            TextField("Phone", text: $phone)
                .textContentType(.telephoneNumber)
                .keyboardType(.phonePad)
            if let url = ParentRole.callURL(phone) {
                Link(destination: url) { Image(systemName: "phone.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Call")
            }
        }
    }

    /// Nothing is picked until the coach says who it is: the exported list never guesses.
    private var roleMenu: some View {
        Menu {
            Picker("Mom or Dad", selection: $role) {
                ForEach(ParentRole.allCases) { Text($0.title).tag($0.rawValue) }
                Text("Not Set").tag("")
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(parent?.title ?? String(localized: "Choose"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(Color.brand)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Mom or Dad")
        .accessibilityValue(parent?.title ?? String(localized: "Not Set"))
    }

    private func row(@ViewBuilder label: () -> some View, @ViewBuilder field: () -> some View) -> some View {
        HStack(spacing: 12) {
            label()
                .frame(width: labelWidth, alignment: .leading)
            Divider()
            field()
        }
        // The lines between the rows start at the fields, under the label they stop.
        .alignmentGuide(.listRowSeparatorLeading) { _ in labelWidth + 12 }
    }
}
