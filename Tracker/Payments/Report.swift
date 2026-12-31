import SwiftUI
import SwiftData

/// PDF reports for the club: one month (payments + practice log) or a whole season (twelve months from the season's start, a grid
/// of kids by month). Built from SwiftUI views, one A4 page at a time, always in light colors.
enum Report: Hashable {
    case month(Int)
    case season(Int)
    /// The team as a list: names, birth and parents. Exported from Kids.
    case kids(KidsList)

    var title: String {
        switch self {
        case .month(let key): tr("Monthly Report · \(monthTitle(key))")
        case .season(let season): tr("Season Report · \(Month.seasonTitle(season))")
        case .kids: tr("Athletes List")
        }
    }

    /// File name without characters iOS won't put in one ("/").
    private var fileName: String {
        switch self {
        case .month(let key): "CoachBoard \(monthTitle(key)).pdf"
        case .season(let season):
            "CoachBoard \(tr("Season \(Month.seasonTitle(season))").replacingOccurrences(of: "/", with: "-")).pdf"
        case .kids: "CoachBoard \(tr("Athletes List")).pdf"
        }
    }

    /// Writes the PDF to a temporary file and returns its URL (nil if it couldn't be written).
    func makePDF(context: ModelContext, language: ReportLanguage) -> URL? {
        ReportText.language = language
        let data = ReportData(context: context)
        let pages: [[ReportBlock]]
        let size: CGSize
        switch self {
        case .month(let key):
            size = CGSize(width: 595, height: 842)          // A4 portrait
            pages = ReportLayout.paginate(monthBlocks(key, data), usableHeight: size.height - 2 * ReportStyle.margin - 24)
        case .season(let season):
            size = CGSize(width: 842, height: 595)          // A4 landscape: 12 month columns
            pages = ReportLayout.paginate(seasonBlocks(season, data), usableHeight: size.height - 2 * ReportStyle.margin - 24)
        case .kids(let list):
            size = CGSize(width: 842, height: 595)          // A4 landscape: six columns of names
            pages = ReportLayout.paginate(kidsBlocks(list, context, data, width: size.width - 2 * ReportStyle.margin), usableHeight: size.height - 2 * ReportStyle.margin - 24)
        }

        let folder = FileManager.default.temporaryDirectory.appending(path: "Reports", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: fileName)
        var box = CGRect(origin: .zero, size: size)
        guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        for (index, blocks) in pages.enumerated() {
            let page = ReportPage(blocks: blocks, footer: title, number: index + 1, count: pages.count, size: size)
            let renderer = ImageRenderer(content: page)
            renderer.proposedSize = ProposedViewSize(size)
            // At 1x the half-point lines between rows round to nothing and disappear.
            renderer.scale = 2
            renderer.render { _, draw in
                pdf.beginPDFPage(nil)
                draw(pdf)
                pdf.endPDFPage()
            }
        }
        pdf.closePDF()
        return url
    }

    // MARK: Monthly

    private func monthBlocks(_ key: Int, _ data: ReportData) -> [ReportSection] {
        let entries = data.entries(month: key)
        let total = entries.reduce(0) { $0 + $1.lineTotal }
        let collected = entries.reduce(0) { $0 + $1.collected }
        let days = data.practiceDays(month: key)
        let held = days.filter { $0.logged && $0.held }.count
        let missed = days.filter { $0.logged && !$0.held }.count

        var sections = [ReportSection(rows: [
            ReportHeader(kicker: tr("Monthly Report"), title: monthTitle(key), coach: data.coachName).block,
            ReportTotals(items: [
                (tr("Collected"), Money.format(collected)),
                (tr("Missing"), Money.format(total - collected)),
                (tr("Total"), Money.format(total)),
                (tr("Paid"), "\(entries.filter(\.settled).count)/\(entries.count)"),
                (tr("Practices"), "\(held)"),
            ]).block,
        ])]

        let columns: [ReportColumn] = [
            .init(tr("Athlete"), width: nil),
            .init(tr("Fee"), width: 100),
            .init(tr("Amount"), width: 56, alignment: .trailing),
            .init(tr("Monthly Fee"), width: 76),
            .init(tr("Registration"), width: 76),
            .init(tr("Extras"), width: 70, alignment: .trailing),
        ]
        sections.append(ReportSection(
            title: ReportSectionTitle(text: tr("Payments")).block,
            header: ReportRow(columns: columns, cells: columns.map { .text($0.title) }, isHeader: true).block,
            rows: entries.isEmpty
                ? [ReportNote(text: tr("No athletes on this month's list.")).block]
                : entries.map { entry in
                    ReportRow(columns: columns, cells: [
                        .text(entry.kid.map { "\($0.flag) \($0.fullName)" } ?? ""),
                        .text(feeTitle(entry)),
                        .text(Money.format(entry.amount)),
                        entry.paid ? .good(tr("Paid")) : .bad(tr("Not paid")),
                        entry.registrationPaid ? .good(Money.format(entry.registrationAmount)) : .text("–"),
                        extras(entry),
                    ]).block
                }
        ))

        // The note takes the rest of the A4 page's width, so its lines can be measured.
        let noteWidth = 595 - 2 * ReportStyle.margin - 120 - 100 - 2 * ReportRow.spacing
        let practiceColumns: [ReportColumn] = [
            .init(tr("Day"), width: 120),
            .init(tr("Practice"), width: 100),
            .init(tr("Note"), width: noteWidth),
        ]
        sections.append(ReportSection(
            title: ReportSectionTitle(text: tr("Practice · \(held) held · \(missed) missed")).block,
            header: ReportRow(columns: practiceColumns, cells: practiceColumns.map { .text($0.title) }, isHeader: true).block,
            rows: days.isEmpty
                ? [ReportNote(text: tr("Nothing logged in the practice calendar this month.")).block]
                : days.map { day in
                    ReportRow(columns: practiceColumns, cells: [
                        .text(ReportData.date(day.day).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(ReportText.locale))),
                        !day.logged ? .text("–") : day.held ? .good(tr("Held")) : .bad(tr("No Practice")),
                        .text(day.note),
                    ], lines: ReportRow.lines(["", "", day.note], practiceColumns)).block
                }
        ))
        return sections
    }

    // MARK: Season

    private func seasonBlocks(_ season: Int, _ data: ReportData) -> [ReportSection] {
        let months = (0..<12).map { Month.add($0, to: Month.seasonStart(season)) }
        let entries = data.entries(season: season)
        let byKid = Dictionary(grouping: entries.filter { $0.kid != nil }, by: { $0.kid!.persistentModelID })
        let kids = byKid.values.compactMap(\.first?.kid)
            .sorted { $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending }
        let registrations = entries.filter(\.registrationPaid).count
        let total = entries.reduce(0) { $0 + $1.lineTotal }
        let collected = entries.reduce(0) { $0 + $1.collected }
        let practice = months.map { key in
            let days = data.practiceDays(month: key)
            return (held: days.filter { $0.logged && $0.held }.count, missed: days.filter { $0.logged && !$0.held }.count)
        }

        var sections = [ReportSection(rows: [
            ReportHeader(kicker: tr("Season Report"), title: Month.seasonTitle(season), coach: data.coachName).block,
            ReportTotals(items: [
                (tr("Collected"), Money.format(collected)),
                (tr("Missing"), Money.format(total - collected)),
                (tr("Total"), Money.format(total)),
                (tr("Registrations"), "\(registrations)"),
                (tr("Practices"), "\(practice.reduce(0) { $0 + $1.held })"),
            ]).block,
        ])]

        let monthWidth: CGFloat = 40
        let columns: [ReportColumn] = [.init(tr("Athlete"), width: nil)]
            + months.map { .init(monthShort($0), width: monthWidth, alignment: .center) }
            + [.init(tr("Reg."), width: 48, alignment: .center),
               .init(tr("Paid"), width: 56, alignment: .trailing)]
        var rows: [ReportBlock] = kids.map { kid in
            let mine = byKid[kid.persistentModelID] ?? []
            let paid = mine.reduce(0) { $0 + $1.collected }
            let registration = mine.first(where: \.registrationPaid).map { monthShort($0.month) }
            return ReportRow(columns: columns, cells: [.text("\(kid.flag) \(kid.fullName)")]
                + months.map { key in
                    guard let entry = mine.first(where: { $0.month == key }) else { return .text("") }
                    return entry.settled ? .good("✓") : .bad("✗")
                }
                + [registration.map { .good($0) } ?? .text("–"), .text(Money.format(paid))]).block
        }
        if kids.isEmpty { rows = [ReportNote(text: tr("No payments recorded this season.")).block] }
        sections.append(ReportSection(
            title: ReportSectionTitle(text: tr("Payments · ✓ paid · ✗ not paid")).block,
            header: ReportRow(columns: columns, cells: columns.map { .text($0.title) }, isHeader: true).block,
            rows: rows
        ))

        let perMonth: [ReportColumn] = [.init("", width: nil)] + months.map { .init(monthShort($0), width: monthWidth, alignment: .center) } + [.init("", width: 110, alignment: .trailing)]
        // Months that haven't started yet stay blank instead of showing zeros.
        let current = Month.key(.now)
        func cell(_ key: Int, _ value: Int, good: Bool = false, bad: Bool = false) -> ReportCell {
            if key > current { return .text("") }
            if good { return .good("\(value)") }
            if bad && value > 0 { return .bad("\(value)") }
            return .text("\(value)")
        }
        func monthTotal(_ key: Int, paidOnly: Bool) -> Int {
            entries.filter { $0.month == key }.reduce(0) { $0 + (paidOnly ? $1.collected : $1.lineTotal) }
        }
        sections.append(ReportSection(
            title: ReportSectionTitle(text: tr("Month by Month")).block,
            header: ReportRow(columns: perMonth, cells: perMonth.map { .text($0.title) }, isHeader: true).block,
            rows: [
                ReportRow(columns: perMonth, cells: [.text(tr("Collected (\(Money.symbol))"))] + months.map { cell($0, monthTotal($0, paidOnly: true)) } + [.text(Money.format(collected))]).block,
                ReportRow(columns: perMonth, cells: [.text(tr("Total (\(Money.symbol))"))] + months.map { cell($0, monthTotal($0, paidOnly: false)) } + [.text(Money.format(total))]).block,
                ReportRow(columns: perMonth, cells: [.text(tr("Practices held"))] + zip(months, practice).map { cell($0, $1.held, good: true) } + [.text("\(practice.reduce(0) { $0 + $1.held })")]).block,
                ReportRow(columns: perMonth, cells: [.text(tr("Practices missed"))] + zip(months, practice).map { cell($0, $1.missed, bad: true) } + [.text("\(practice.reduce(0) { $0 + $1.missed })")]).block,
            ]
        ))
        return sections
    }

    // MARK: Kids

    private func kidsBlocks(_ list: KidsList, _ context: ModelContext, _ data: ReportData, width: CGFloat) -> [ReportSection] {
        let kids = ((try? context.fetch(FetchDescriptor<Kid>())) ?? [])
            .filter { list.kids.contains($0.persistentModelID) }
            .sorted { a, b in
                let order = a.lastName.localizedStandardCompare(b.lastName)
                return (order == .orderedSame ? a.firstName.localizedStandardCompare(b.firstName) : order) == .orderedAscending
            }
        // The chosen columns share the page's width.
        let fields = KidField.allCases.filter(list.fields.contains)
        let available = width - ReportRow.spacing * CGFloat(max(fields.count - 1, 0))
        let unit = available / max(fields.reduce(0) { $0 + $1.weight }, 1)
        let columns = fields.map { ReportColumn(tr($0.title), width: $0.weight * unit) }
        func value(_ field: KidField, _ kid: Kid) -> String {
            let text = switch field {
            case .firstName: kid.firstName
            case .lastName: kid.lastName
            case .birthDate: kid.birthDateUnknown ? tr("TBD") : kid.birthDate.formatted(
                .dateTime.day(.twoDigits).month(.twoDigits).year().locale(ReportText.locale))
            case .birthPlace: kid.birthPlace
            case .mother: kid.parentNames(.mother)
            case .motherPhone: kid.parentPhones(.mother)
            case .father: kid.parentNames(.father)
            case .fatherPhone: kid.parentPhones(.father)
            }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? "–" : trimmed
        }
        var sections = [
            ReportSection(rows: [ReportHeader(kicker: tr("Athletes"), title: tr("Athletes List"), coach: data.coachName).block]),
            ReportSection(
                header: ReportRow(columns: columns, cells: columns.map { .text($0.title) }, isHeader: true,
                                  lines: ReportRow.lines(columns.map(\.title), columns)).block,
                rows: kids.map { kid in
                    let values = fields.map { value($0, kid) }
                    return ReportRow(columns: columns, cells: values.map { .text($0) }, lines: ReportRow.lines(values, columns)).block
                }
            ),
        ]
        // A parent with no role fits no column: listed under the table, so nobody goes missing. Only what was asked
        // for: names with a parent column, phone numbers with a phone column.
        let names = !list.fields.isDisjoint(with: [.mother, .father])
        let phones = !list.fields.isDisjoint(with: [.motherPhone, .fatherPhone])
        let notes: [ReportBlock] = kids.compactMap { kid in
            let parents = kid.parentDetails.filter { $0.role == nil }
                .map { [names ? $0.name : "", phones ? $0.phone : ""].filter { !$0.isEmpty }.joined(separator: " ") }
                .filter { !$0.isEmpty }
            return parents.isEmpty ? nil : ReportNote(text: "\(kid.fullName): \(parents.joined(separator: ", "))").block
        }
        if !notes.isEmpty {
            sections.append(ReportSection(title: ReportSectionTitle(text: tr("Parents not marked as mother or father")).block, rows: notes))
        }
        return sections
    }
}

// MARK: - Language

/// The language a report is written in, picked in the Report menu: the club may want it in Italian while the app
/// is in English, or the other way round.
enum ReportLanguage: String, CaseIterable, Identifiable {
    case english = "en", italian = "it"

    static let storageKey = "reportLanguage"
    /// Italian when the app is in Italian, English otherwise.
    static var automatic: ReportLanguage { Bundle.main.preferredLocalizations.first == "it" ? .italian : .english }

    var id: String { rawValue }
    /// Each name in its own language, like the system's language lists.
    var name: String { self == .english ? "English" : "Italiano" }
    /// The report's language with the phone's region (so dates keep the local order).
    var locale: Locale { Locale(languageCode: .init(rawValue), languageRegion: Locale.current.region) }
}

/// The language of the report being written (reports are built one at a time, on the main thread).
@MainActor
enum ReportText {
    static var language = ReportLanguage.automatic
    static var locale: Locale { language.locale }
}

/// A report string in the report's language instead of the app's.
@MainActor
private func tr(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = ReportText.locale
    return String(localized: resource)
}

/// "November 2026" / "Novembre 2026": capitalized even in languages that write month names in lowercase, since it's a heading.
@MainActor private func monthTitle(_ key: Int) -> String {
    let title = Month.date(key).formatted(.dateTime.month(.wide).year().locale(ReportText.locale))
    return title.prefix(1).uppercased(with: ReportText.locale) + title.dropFirst()
}

@MainActor private func monthShort(_ key: Int) -> String {
    Month.date(key).formatted(.dateTime.month(.abbreviated).locale(ReportText.locale))
}

/// The plan's name: the coach's own name as written, the built-in ones in the report's language.
@MainActor private func feeTitle(_ entry: PaymentEntry) -> String {
    let plan = entry.fee.plan
    if let plan, plan.name.trimmingCharacters(in: .whitespaces).isEmpty {
        switch plan.id {
        case "standard": return tr("Standard")
        case "sibling": return tr("With sibling")
        case "friend": return tr("With friend")
        default: break
        }
    }
    return entry.feeName
}

/// A row's one-off charges: their total, blue when all paid, orange while something is owed.
@MainActor private func extras(_ entry: PaymentEntry) -> ReportCell {
    guard entry.chargesTotal > 0 else { return .text("–") }
    let text = Money.format(entry.chargesTotal)
    return entry.chargesPaid == entry.chargesTotal ? .good(text) : .bad(text)
}

// MARK: - Data

/// Everything a report reads, fetched once.
@MainActor
private struct ReportData {
    let payments: [PaymentEntry]
    let practice: [PracticeDay]
    let coachName: String

    init(context: ModelContext) {
        payments = ((try? context.fetch(FetchDescriptor<PaymentEntry>())) ?? []).filter { $0.kid != nil }
        practice = (try? context.fetch(FetchDescriptor<PracticeDay>(sortBy: [SortDescriptor(\.day)]))) ?? []
        let coach = (try? context.fetch(FetchDescriptor<Coach>()))?.first
        let name = "\(coach?.firstName ?? "") \(coach?.lastName ?? "")".trimmingCharacters(in: .whitespaces)
        coachName = name.isEmpty ? tr("Coach") : name
    }

    /// Same order as the Payments tab: unpaid first, then A–Z.
    func entries(month: Int) -> [PaymentEntry] {
        payments.filter { $0.month == month }.sorted { a, b in
            if a.settled != b.settled { return !a.settled }
            return (a.kid?.fullName ?? "").localizedStandardCompare(b.kid?.fullName ?? "") == .orderedAscending
        }
    }

    func entries(season: Int) -> [PaymentEntry] {
        payments.filter { Month.season($0.month) == season }
    }

    func practiceDays(month: Int) -> [PracticeDay] {
        practice.filter { $0.day / 100 == month && ($0.logged || !$0.note.isEmpty) }
    }

    static func date(_ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: day / 10000, month: day / 100 % 100, day: day % 100)) ?? .now
    }
}

// MARK: - Layout

enum ReportStyle {
    static let margin: CGFloat = 36
    static let good = Color(red: 0.102, green: 0.435, blue: 0.769)   // the app's blue (light mode)
    static let bad = Color(red: 0.85, green: 0.42, blue: 0.0)
}

/// A piece of a page with a known height, so pages can be filled without measuring.
struct ReportBlock {
    let height: CGFloat
    let view: AnyView
}

/// A run of blocks; when a table continues on the next page its header row is repeated there.
struct ReportSection {
    var title: ReportBlock?
    var header: ReportBlock?
    var rows: [ReportBlock]

    init(title: ReportBlock? = nil, header: ReportBlock? = nil, rows: [ReportBlock]) {
        self.title = title
        self.header = header
        self.rows = rows
    }
}

enum ReportLayout {
    static func paginate(_ sections: [ReportSection], usableHeight: CGFloat) -> [[ReportBlock]] {
        var pages: [[ReportBlock]] = [[]]
        var used: CGFloat = 0
        func newPage() { pages.append([]); used = 0 }
        func place(_ block: ReportBlock) { pages[pages.count - 1].append(block); used += block.height }

        for section in sections {
            let lead = [section.title, section.header].compactMap { $0 }
            let leadHeight = lead.reduce(0) { $0 + $1.height }
            // Keep a title and header together with at least one row.
            if used > 0 && used + leadHeight + (section.rows.first?.height ?? 0) > usableHeight { newPage() }
            lead.forEach(place)
            for row in section.rows {
                if used + row.height > usableHeight {
                    newPage()
                    if let header = section.header { place(header) }
                }
                place(row)
            }
        }
        return pages
    }
}

private struct ReportPage: View {
    let blocks: [ReportBlock]
    let footer: String
    let number: Int
    let count: Int
    let size: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks.indices, id: \.self) { blocks[$0].view.frame(height: blocks[$0].height, alignment: .top) }
            Spacer(minLength: 0)
            HStack {
                Text(verbatim: "CoachBoard · \(footer)")
                Spacer()
                Text(verbatim: tr("Page \(number) of \(count)"))
            }
            .font(.system(size: 8))
            .foregroundStyle(.secondary)
            .frame(height: 24, alignment: .bottom)
        }
        .padding(ReportStyle.margin)
        .frame(width: size.width, height: size.height)
        .background(.white)
        .environment(\.colorScheme, .light)
    }
}

private struct ReportHeader: View {
    let kicker: String
    let title: String
    let coach: String

    var block: ReportBlock { ReportBlock(height: 74, view: AnyView(self)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(kicker.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(ReportStyle.good)
            Text(title)
                .font(.system(size: 24, weight: .bold))
            Text(verbatim: "\(coach) · \(Date.now.formatted(.dateTime.day().month(.wide).year().locale(ReportText.locale)))")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ReportTotals: View {
    let items: [(String, String)]

    var block: ReportBlock { ReportBlock(height: 62, view: AnyView(self)) }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    Text(items[index].0).font(.system(size: 8)).foregroundStyle(.secondary)
                    Text(items[index].1).font(.system(size: 15, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                .background(Color(white: 0.95), in: .rect(cornerRadius: 8))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ReportSectionTitle: View {
    let text: String

    var block: ReportBlock { ReportBlock(height: 30, view: AnyView(self)) }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.bottom, 6)
    }
}

private struct ReportNote: View {
    let text: String

    var block: ReportBlock { ReportBlock(height: 22, view: AnyView(self)) }

    var body: some View {
        Text(text).font(.system(size: 9)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct ReportColumn {
    let title: String
    let width: CGFloat?
    let alignment: Alignment

    init(_ title: String, width: CGFloat?, alignment: Alignment = .leading) {
        self.title = title
        self.width = width
        self.alignment = alignment
    }
}

enum ReportCell {
    case text(String), good(String), bad(String)
}

private struct ReportRow: View {
    let columns: [ReportColumn]
    let cells: [ReportCell]
    var isHeader = false
    var lines = 1

    static let spacing: CGFloat = 6

    /// How many lines these texts need in their columns (at most four), measured with the rows' font.
    static func lines(_ texts: [String], _ columns: [ReportColumn]) -> Int {
        let font = UIFont.systemFont(ofSize: 9)
        let needed = zip(texts, columns).map { text, column in
            guard let width = column.width else { return 1 }
            let height = (text as NSString).boundingRect(
                with: CGSize(width: width - 1, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                attributes: [.font: font], context: nil).height
            return Int((height / font.lineHeight).rounded())
        }
        return min(max(needed.max() ?? 1, 1), 4)
    }

    var block: ReportBlock { ReportBlock(height: 19 + CGFloat(lines - 1) * 11, view: AnyView(self)) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Self.spacing) {
                ForEach(columns.indices, id: \.self) { index in
                    cell(cells.indices.contains(index) ? cells[index] : .text(""))
                        .lineLimit(lines)
                        .frame(maxWidth: columns[index].width ?? .infinity, alignment: columns[index].alignment)
                        .frame(width: columns[index].width)
                }
            }
            .frame(maxHeight: .infinity)
            Rectangle().fill(Color(white: isHeader ? 0.75 : 0.9)).frame(height: 0.5)
        }
    }

    @ViewBuilder private func cell(_ cell: ReportCell) -> some View {
        switch cell {
        case .text(let text):
            Text(text)
                .font(.system(size: isHeader ? 8 : 9, weight: isHeader ? .semibold : .regular))
                .foregroundStyle(isHeader ? .secondary : .primary)
        case .good(let text):
            Text(text).font(.system(size: 9, weight: .semibold)).foregroundStyle(ReportStyle.good)
        case .bad(let text):
            Text(text).font(.system(size: 9, weight: .semibold)).foregroundStyle(ReportStyle.bad)
        }
    }
}
