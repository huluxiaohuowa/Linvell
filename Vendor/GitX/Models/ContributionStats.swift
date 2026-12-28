import Foundation

struct DailyContribution: Identifiable, Hashable, Sendable {
    /// ISO local date string `yyyy-MM-dd`
    let id: String
    let date: Date
    let count: Int
    let repoBreakdown: [String: Int]

    var intensityLevel: Int {
        switch count {
        case ...0: return 0
        case 1...2: return 1
        case 3...5: return 2
        case 6...10: return 3
        default: return 4
        }
    }
}

struct HeatmapWeek: Identifiable, Hashable, Sendable {
    let id: Int
    let startDate: Date
    /// Always 7 slots (Sunday = 0 ... Saturday = 6). `nil` if outside the rolling range.
    let days: [DailyContribution?]
    let monthLabel: String?
}

struct WeeklyTrendPoint: Identifiable, Hashable, Sendable {
    var id: Date { weekStart }
    let weekStart: Date
    let label: String
    let count: Int
}

struct RepoActivityStat: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let accentIndex: Int
    let commitCount: Int
    let share: Double
}

struct AuthorStat: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let commitCount: Int
    let share: Double
}

struct HotFileStat: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let changeCount: Int
}

struct StatsSnapshot: Equatable, Sendable {
    let totalCommits: Int
    let todayCommits: Int
    let weekCommits: Int
    let activeDays: Int
    let activeRepoCount: Int
    let currentStreak: Int
    let longestStreak: Int
    let weeks: [HeatmapWeek]
    let weeklyTrend: [WeeklyTrendPoint]
    let repoActivity: [RepoActivityStat]
    let authors: [AuthorStat]
    let hotFiles: [HotFileStat]
    let generatedAt: Date

    static let empty = StatsSnapshot(
        totalCommits: 0,
        todayCommits: 0,
        weekCommits: 0,
        activeDays: 0,
        activeRepoCount: 0,
        currentStreak: 0,
        longestStreak: 0,
        weeks: [],
        weeklyTrend: [],
        repoActivity: [],
        authors: [],
        hotFiles: [],
        generatedAt: Date()
    )
}
