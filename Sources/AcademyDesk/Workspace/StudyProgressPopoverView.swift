import AcademyDeskCore
import AppKit
import SwiftUI

/// Native SwiftUI popover displaying passively-parsed Math Academy `/learn` progress
/// (today's XP & daily goal, course progress details, prerequisite courses, and chapter breakdown).
/// Zero extra HTTP/API requests: populated exclusively from the already-loaded `/learn` DOM.
struct StudyProgressPopoverView: View {
    let snapshot: StudyProgressSnapshot?
    let isDarkMode: Bool
    let onOpenLearn: () -> Void

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let numberFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.groupingSeparator = " "
        return nf
    }()

    private func fmtInt(_ value: Int) -> String {
        Self.numberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let snap = snapshot, snap.hasAnyData {
                todayHeroCard(snap)

                if snap.courseName != nil || snap.coursePercent != nil || snap.remainingXP != nil || snap.estimatedCompletionText != nil {
                    courseSummaryCard(snap)
                }

                if !snap.relatedCourses.isEmpty {
                    relatedCoursesSection(snap.relatedCourses)
                }

                if !snap.chapters.isEmpty {
                    chaptersSection(snap.chapters)
                }

                footerRow(updatedAt: snap.updatedAt)
            } else {
                emptyStateView
            }
        }
        .padding(16)
        .frame(width: 344)
    }

    // MARK: - Today Hero Section

    @ViewBuilder
    private func todayHeroCard(_ snap: StudyProgressSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Сегодня")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                if snap.isDailyGoalReached {
                    Label("Цель выполнена", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.green)
                } else if let tasks = snap.todayTasksCount {
                    Text(tasksLabel(tasks))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if let today = snap.todayXP, let goal = snap.dailyGoalXP, goal > 0 {
                    Text(fmtInt(today))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(snap.isDailyGoalReached ? Color.green : Color.primary)
                    Text("/ \(fmtInt(goal)) XP")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else if let today = snap.todayXP {
                    Text("\(fmtInt(today)) XP")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                } else if let total = snap.totalXP {
                    Text("\(fmtInt(total)) XP")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("всего")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let pace = snap.paceText {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Темп")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                        Text(pace)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }
                }
            }

            if let today = snap.todayXP, let goal = snap.dailyGoalXP, goal > 0 {
                let frac = max(0.0, min(1.0, Double(today) / Double(goal)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(isDarkMode ? 0.12 : 0.08))
                        Capsule()
                            .fill(snap.isDailyGoalReached ? Color.green : Color.accentColor)
                            .frame(width: max(frac > 0 ? 6 : 0, geo.size.width * frac))
                    }
                }
                .frame(height: 6)
            }

            // Secondary metric chips row
            HStack(spacing: 8) {
                if let total = snap.totalXP {
                    metricChip(icon: "star.fill", title: "Всего", value: "\(fmtInt(total)) XP")
                }
                if let streak = snap.streakDays, streak > 0 {
                    metricChip(icon: "flame.fill", title: "Серия", value: "\(streak) дн.")
                }
                if let tasks = snap.todayTasksCount, snap.isDailyGoalReached {
                    metricChip(icon: "checkmark.seal", title: "Задач", value: "\(tasks)")
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(isDarkMode ? 0.06 : 0.045))
        )
    }

    @ViewBuilder
    private func metricChip(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(Color.primary.opacity(isDarkMode ? 0.08 : 0.06))
        )
    }

    // MARK: - Course Progress Card

    @ViewBuilder
    private func courseSummaryCard(_ snap: StudyProgressSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Текущий курс")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Text(snap.courseName ?? "Курс Math Academy")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                if let pct = snap.coursePercent {
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(isDarkMode ? 0.14 : 0.10), lineWidth: 3.2)
                        Circle()
                            .trim(from: 0, to: CGFloat(pct) / 100.0)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(pct)%")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                    .frame(width: 40, height: 40)
                }
            }

            let rows = courseDetailRows(snap)
            if !rows.isEmpty {
                VStack(spacing: 5) {
                    ForEach(rows, id: \.0) { label, value in
                        HStack {
                            Text(label)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(value)
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(isDarkMode ? 0.06 : 0.045))
        )
    }

    private func courseDetailRows(_ snap: StudyProgressSnapshot) -> [(String, String)] {
        var rows: [(String, String)] = []
        if let rem = snap.remainingXP {
            rows.append(("Осталось", "\(fmtInt(rem)) XP"))
        }
        if let est = snap.estimatedCompletionText, !est.isEmpty {
            rows.append(("Ожидаемое завершение", est))
        }
        if let start = snap.startDateText, !start.isEmpty {
            rows.append(("Дата начала", start))
        }
        if let end = snap.endDateText, !end.isEmpty {
            rows.append(("Дата окончания", end))
        }
        return rows
    }

    // MARK: - Related / Prerequisite Courses

    @ViewBuilder
    private func relatedCoursesSection(_ courses: [StudyProgressSnapshot.RelatedCourse]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Связанные курсы")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(spacing: 5) {
                ForEach(courses) { item in
                    HStack(spacing: 8) {
                        Text(item.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Text("\(item.percent)%")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(Color.primary.opacity(isDarkMode ? 0.10 : 0.07))
                            )
                    }
                }
            }
        }
    }

    // MARK: - Chapters Breakdown

    @ViewBuilder
    private func chaptersSection(_ chapters: [StudyProgressSnapshot.ChapterProgress]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Разделы курса")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Text("\(chapters.count)")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(chapters) { ch in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(ch.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                                Text("\(Int((ch.progress * 100).rounded()))%")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(isDarkMode ? 0.11 : 0.08))
                                    Capsule()
                                        .fill(ch.progress >= 0.999 ? Color.green : Color.accentColor)
                                        .frame(width: max(ch.progress > 0 ? 4 : 0, geo.size.width * ch.progress))
                                }
                            }
                            .frame(height: 4)
                        }
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(maxHeight: 196)
        }
    }

    // MARK: - Empty State & Footer

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Прогресс Math Academy")
                    .font(.system(size: 13.5, weight: .semibold))
            }

            Text("Данные за сегодня и прогресс по курсу подтягиваются автоматически со страницы /learn — без лишних запросов к серверу.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onOpenLearn) {
                Label("Открыть /learn", systemImage: "arrow.up.right.square")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private func footerRow(updatedAt: Date) -> some View {
        HStack {
            Text("Синхронизировано в \(Self.timeFormatter.string(from: updatedAt))")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Открыть /learn", action: onOpenLearn)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
        }
        .padding(.top, 2)
    }

    private func tasksLabel(_ count: Int) -> String {
        let mod10 = count % 10
        let mod100 = count % 100
        if mod10 == 1 && mod100 != 11 { return "\(count) задача" }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return "\(count) задачи" }
        return "\(count) задач"
    }
}
