import Foundation

/// Passively parsed snapshot of Math Academy `/learn` progress (read strictly from already-loaded DOM,
/// zero extra network/API requests!). Persisted locally so daily progress remains visible while solving lessons.
public struct StudyProgressSnapshot: Codable, Equatable, Sendable {
    public struct RelatedCourse: Codable, Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var percent: Int

        public init(name: String, percent: Int) {
            self.name = name
            self.percent = percent
        }
    }

    public struct ChapterProgress: Codable, Equatable, Sendable, Identifiable {
        public var id: String { title }
        public var title: String
        public var progress: Double // 0.0 ... 1.0

        public init(title: String, progress: Double) {
            self.title = title
            self.progress = max(0.0, min(1.0, progress))
        }
    }

    public var todayXP: Int?
    public var dailyGoalXP: Int?
    public var todayTasksCount: Int?
    public var streakDays: Int?

    public var courseName: String?
    public var coursePercent: Int?
    public var remainingXP: Int?
    public var totalXP: Int?
    public var paceText: String?
    public var startDateText: String?
    public var endDateText: String?
    public var estimatedCompletionText: String?

    public var relatedCourses: [RelatedCourse]
    public var chapters: [ChapterProgress]
    public var updatedAt: Date

    public init(
        todayXP: Int? = nil,
        dailyGoalXP: Int? = nil,
        todayTasksCount: Int? = nil,
        streakDays: Int? = nil,
        courseName: String? = nil,
        coursePercent: Int? = nil,
        remainingXP: Int? = nil,
        totalXP: Int? = nil,
        paceText: String? = nil,
        startDateText: String? = nil,
        endDateText: String? = nil,
        estimatedCompletionText: String? = nil,
        relatedCourses: [RelatedCourse] = [],
        chapters: [ChapterProgress] = [],
        updatedAt: Date = Date()
    ) {
        self.todayXP = todayXP
        self.dailyGoalXP = dailyGoalXP
        self.todayTasksCount = todayTasksCount
        self.streakDays = streakDays
        self.courseName = courseName
        self.coursePercent = coursePercent
        self.remainingXP = remainingXP
        self.totalXP = totalXP
        self.paceText = paceText
        self.startDateText = startDateText
        self.endDateText = endDateText
        self.estimatedCompletionText = estimatedCompletionText
        self.relatedCourses = relatedCourses
        self.chapters = chapters
        self.updatedAt = updatedAt
    }

    public var hasAnyData: Bool {
        todayXP != nil || dailyGoalXP != nil || coursePercent != nil || totalXP != nil ||
        (courseName?.isEmpty == false) || !chapters.isEmpty
    }

    /// Fraction `0...1` for the top Liquid Glass ring indicator (daily goal when known, else course percent).
    public var ringProgress: Double {
        if let today = todayXP, let goal = dailyGoalXP, goal > 0 {
            return max(0.0, min(1.0, Double(today) / Double(goal)))
        }
        if let pct = coursePercent {
            return max(0.0, min(1.0, Double(pct) / 100.0))
        }
        return 0.0
    }

    public var isDailyGoalReached: Bool {
        guard let today = todayXP, let goal = dailyGoalXP, goal > 0 else { return false }
        return today >= goal
    }

    /// Compact title for the always-visible top Liquid Glass capsule.
    public var compactPillTitle: String {
        if let today = todayXP, let goal = dailyGoalXP, goal > 0 {
            return "\(today) / \(goal) XP"
        }
        if let today = todayXP {
            if let pct = coursePercent {
                return "\(today) XP · \(pct)%"
            }
            return "\(today) XP"
        }
        if let pct = coursePercent {
            if let total = totalXP {
                return "\(pct)% · \(total) XP"
            }
            return "\(pct)%"
        }
        if let total = totalXP {
            return "\(total) XP"
        }
        return "Прогресс"
    }

    /// Parses dictionary payload sent by the MathAcademy `/learn` DOM parser over `WKScriptMessage`.
    public static func fromPayload(_ dict: [String: Any], now: Date = Date()) -> StudyProgressSnapshot? {
        func intVal(_ key: String) -> Int? {
            if let n = dict[key] as? NSNumber { return n.intValue }
            if let s = dict[key] as? String {
                let digits = s.filter(\.isNumber)
                return Int(digits)
            }
            return nil
        }
        func strVal(_ key: String) -> String? {
            guard let s = (dict[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !s.isEmpty else { return nil }
            return s
        }

        let relatedRaw = dict["relatedCourses"] as? [[String: Any]] ?? []
        let related: [RelatedCourse] = relatedRaw.compactMap { item in
            guard let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let pct = (item["percent"] as? NSNumber)?.intValue else { return nil }
            return RelatedCourse(name: name, percent: max(0, min(100, pct)))
        }

        let chaptersRaw = dict["chapters"] as? [[String: Any]] ?? []
        let chapters: [ChapterProgress] = chaptersRaw.compactMap { item in
            guard let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { return nil }
            let prog = (item["progress"] as? NSNumber)?.doubleValue ?? 0.0
            return ChapterProgress(title: title, progress: prog)
        }

        let snap = StudyProgressSnapshot(
            todayXP: intVal("todayXP"),
            dailyGoalXP: intVal("dailyGoalXP"),
            todayTasksCount: intVal("todayTasksCount"),
            streakDays: intVal("streakDays"),
            courseName: strVal("courseName"),
            coursePercent: intVal("coursePercent").map { max(0, min(100, $0)) },
            remainingXP: intVal("remainingXP"),
            totalXP: intVal("totalXP"),
            paceText: strVal("paceText"),
            startDateText: strVal("startDateText"),
            endDateText: strVal("endDateText"),
            estimatedCompletionText: strVal("estimatedCompletionText"),
            relatedCourses: related,
            chapters: chapters,
            updatedAt: now
        )
        return snap.hasAnyData ? snap : nil
    }

    /// Merges a fresh partial DOM read with an existing snapshot so dynamically-revealed popup fields
    /// (like chapters or pace) are retained across subsequent `/learn` reads for the same course.
    public func merging(with incoming: StudyProgressSnapshot) -> StudyProgressSnapshot {
        let sameCourse: Bool = {
            guard let oldName = courseName?.lowercased(), let newName = incoming.courseName?.lowercased() else {
                return true
            }
            return oldName == newName
        }()
        let sameDay = Calendar.current.isDate(updatedAt, inSameDayAs: incoming.updatedAt)

        return StudyProgressSnapshot(
            todayXP: incoming.todayXP ?? (sameDay ? todayXP : nil),
            dailyGoalXP: incoming.dailyGoalXP ?? dailyGoalXP,
            todayTasksCount: incoming.todayTasksCount ?? (sameDay ? todayTasksCount : nil),
            streakDays: incoming.streakDays ?? streakDays,
            courseName: incoming.courseName ?? courseName,
            coursePercent: incoming.coursePercent ?? (sameCourse ? coursePercent : nil),
            remainingXP: incoming.remainingXP ?? (sameCourse ? remainingXP : nil),
            totalXP: incoming.totalXP ?? totalXP,
            paceText: incoming.paceText ?? paceText,
            startDateText: incoming.startDateText ?? (sameCourse ? startDateText : nil),
            endDateText: incoming.endDateText ?? (sameCourse ? endDateText : nil),
            estimatedCompletionText: incoming.estimatedCompletionText ?? (sameCourse ? estimatedCompletionText : nil),
            relatedCourses: !incoming.relatedCourses.isEmpty ? incoming.relatedCourses : (sameCourse ? relatedCourses : []),
            chapters: !incoming.chapters.isEmpty ? incoming.chapters : (sameCourse ? chapters : []),
            updatedAt: incoming.updatedAt
        )
    }
}
