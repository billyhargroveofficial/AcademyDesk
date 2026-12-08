import AcademyDeskCore
import AppKit
import SwiftUI

struct BoardLibraryPopoverView: View {
    let entries: [BoardEntry]
    let activeLessonID: UUID?
    let isViewingFormulas: Bool
    let folderURL: URL

    var onSelectEntry: (BoardEntry) -> Void
    var onCreateNewLesson: () -> Void
    var onRenameEntry: (BoardEntry, String) -> Void
    var onRevealInFinder: (BoardEntry) -> Void
    var onTrashEntry: (BoardEntry) -> Void
    var onOpenFolderInFinder: () -> Void
    var onChooseFolder: () -> Void
    var onClose: () -> Void

    @State private var query: String = ""
    @State private var renamingID: UUID? = nil
    @State private var renameDraft: String = ""
    @FocusState private var searchFocused: Bool

    private var filtered: [BoardEntry] {
        BoardLibraryStore.filterEntries(entries, query: query)
    }

    private var formulaEntries: [BoardEntry] {
        filtered.filter(\.isFormulaReference)
    }

    private var lessonSections: [(title: String, items: [BoardEntry])] {
        let lessons = filtered.filter { !$0.isFormulaReference }
        guard !lessons.isEmpty else { return [] }

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let weekAgo = cal.date(byAdding: .day, value: -7, to: today)!

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"

        var todayList: [BoardEntry] = []
        var yesterdayList: [BoardEntry] = []
        var weekList: [BoardEntry] = []
        var olderList: [BoardEntry] = []

        for item in lessons {
            let refDate: Date
            if let dayStr = item.lessonDay, let parsed = df.date(from: dayStr) {
                refDate = parsed
            } else {
                refDate = item.modifiedAt
            }
            let d = cal.startOfDay(for: refDate)
            if d >= today {
                todayList.append(item)
            } else if d >= yesterday {
                yesterdayList.append(item)
            } else if d >= weekAgo {
                weekList.append(item)
            } else {
                olderList.append(item)
            }
        }

        var out: [(String, [BoardEntry])] = []
        if !todayList.isEmpty { out.append(("Сегодня", todayList)) }
        if !yesterdayList.isEmpty { out.append(("Вчера", yesterdayList)) }
        if !weekList.isEmpty { out.append(("На этой неделе", weekList)) }
        if !olderList.isEmpty { out.append(("Ранее", olderList)) }
        return out
    }

    private var shortenedFolderPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if folderURL.path.hasPrefix(home) {
            return "~" + folderURL.path.dropFirst(home.count)
        }
        return folderURL.path
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search & Quick New Lesson Header
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Поиск уроков и дат (2026-12-08…)", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($searchFocused)
                        .onSubmit {
                            if let first = filtered.first {
                                onSelectEntry(first)
                                onClose()
                            }
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Button {
                    onCreateNewLesson()
                    onClose()
                } label: {
                    Label("Новый", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(height: 22)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .help("Создать новый файл урока (⌘N)")
            }
            .padding(12)

            Divider()

            // Scrollable Pinned Formulas + Date-Grouped Lessons
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    // Pinned Formula Reference(s)
                    if !formulaEntries.isEmpty {
                        ForEach(formulaEntries) { entry in
                            pinnedFormulaRow(entry)
                        }
                        if !lessonSections.isEmpty {
                            Divider().padding(.vertical, 4)
                        }
                    }

                    if lessonSections.isEmpty && formulaEntries.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.system(size: 24))
                                .foregroundStyle(.tertiary)
                            Text(query.isEmpty ? "В папке пока нет уроков" : "Ничего не найдено")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        ForEach(lessonSections, id: \.title) { section in
                            Text(section.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.top, 6)

                            ForEach(section.items) { entry in
                                lessonRow(entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }

            Divider()

            // Footer: Folder path + Finder + Choose Folder
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(shortenedFolderPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("В Finder") {
                    onOpenFolderInFinder()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.accentColor)

                Button("Папка…") {
                    onChooseFolder()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .frame(width: 440, height: 500)
        .onAppear {
            searchFocused = true
        }
    }

    private func pinnedFormulaRow(_ entry: BoardEntry) -> some View {
        let isSelected = isViewingFormulas
        return HStack(spacing: 8) {
            Image(systemName: "pin.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.16), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("Закреплённый справочник · ⌘⇧F")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(relativeTime(entry.modifiedAt))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)

            rowMenu(entry)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectEntry(entry)
            onClose()
        }
    }

    private func lessonRow(_ entry: BoardEntry) -> some View {
        let isSelected = (!isViewingFormulas && entry.id == activeLessonID)
        return HStack(spacing: 8) {
            Image(systemName: isSelected ? "doc.fill" : "doc")
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .frame(width: 18)

            if renamingID == entry.id {
                TextField("Название", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))
                    .onSubmit {
                        commitRename(entry)
                    }
                Button("OK") { commitRename(entry) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                    if let day = entry.lessonDay {
                        Text("\(day) · \(relativeTime(entry.modifiedAt))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                rowMenu(entry)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard renamingID != entry.id else { return }
            onSelectEntry(entry)
            onClose()
        }
    }

    private func rowMenu(_ entry: BoardEntry) -> some View {
        Menu {
            Button("Переименовать") {
                renameDraft = entry.title
                renamingID = entry.id
            }
            Button("Показать в Finder") {
                onRevealInFinder(entry)
            }
            if !entry.isFormulaReference {
                Divider()
                Button("В Корзину", role: .destructive) {
                    onTrashEntry(entry)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func commitRename(_ entry: BoardEntry) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingID = nil
        if !trimmed.isEmpty && trimmed != entry.title {
            onRenameEntry(entry, trimmed)
        }
    }

    private func relativeTime(_ date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 45 {
            return "только что"
        }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.unitsStyle = .abbreviated
        return f.localizedString(for: date, relativeTo: Date())
    }
}
