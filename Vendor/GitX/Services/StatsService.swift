import Foundation

enum StatsService {
    private static let isoFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()

    private static let shortDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M/d"
        return fmt
    }()

    private static let monthFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月"
        return fmt
    }()

    /// Pure calculation helper (fully unit-testable).
    static func buildStatsSnapshot(
        dailyRepoCounts: [String: [String: Int]],
        repoMeta: [(id: UUID, name: String, accentIndex: Int)],
        authors: [AuthorStat] = [],
        hotFiles: [HotFileStat] = [],
        today: Date = Date()
    ) -> StatsSnapshot {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: today)

        // Start 52 full weeks prior aligned to Sunday
        let weekday = calendar.component(.weekday, from: todayStart) // 1 = Sun ... 7 = Sat
        let daysFromSunday = weekday - 1
        let thisWeekSunday = calendar.date(byAdding: .day, value: -daysFromSunday, to: todayStart) ?? todayStart
        let gridStart = calendar.date(byAdding: .day, value: -(52 * 7), to: thisWeekSunday) ?? todayStart

        var weeks: [HeatmapWeek] = []
        var lastMonthLabel: String?
        var activeDays = 0
        var totalCommits = 0
        var weekCommits = 0
        var repoTotals: [String: Int] = [:]

        // Build lookup for daily totals
        var dailyTotals: [String: Int] = [:]
        for (dateKey, breakdown) in dailyRepoCounts {
            let sum = breakdown.values.reduce(0, +)
            dailyTotals[dateKey] = sum
            for (repoName, count) in breakdown {
                repoTotals[repoName, default: 0] += count
            }
        }

        let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        var weeklyTrend: [WeeklyTrendPoint] = []

        for weekIndex in 0..<53 {
            guard let weekStart = calendar.date(byAdding: .day, value: weekIndex * 7, to: gridStart) else {
                continue
            }
            var days: [DailyContribution?] = []
            var weekSum = 0

            let currentMonth = monthFormatter.string(from: weekStart)
            let monthLabel: String?
            if currentMonth != lastMonthLabel {
                monthLabel = currentMonth
                lastMonthLabel = currentMonth
            } else {
                monthLabel = nil
            }

            for dayOffset in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: dayOffset, to: weekStart) else {
                    days.append(nil)
                    continue
                }
                if day > todayStart {
                    days.append(nil)
                    continue
                }
                let key = isoFormatter.string(from: day)
                let breakdown = dailyRepoCounts[key] ?? [:]
                let count = breakdown.values.reduce(0, +)
                totalCommits += count
                weekSum += count
                if count > 0 { activeDays += 1 }
                if day >= sevenDaysAgo { weekCommits += count }

                days.append(DailyContribution(
                    id: key,
                    date: day,
                    count: count,
                    repoBreakdown: breakdown
                ))
            }

            weeks.append(HeatmapWeek(
                id: weekIndex,
                startDate: weekStart,
                days: days,
                monthLabel: monthLabel
            ))

            if weekIndex >= 41 {
                weeklyTrend.append(WeeklyTrendPoint(
                    weekStart: weekStart,
                    label: shortDateFormatter.string(from: weekStart),
                    count: weekSum
                ))
            }
        }

        let todayKey = isoFormatter.string(from: todayStart)
        let todayCommits = dailyTotals[todayKey] ?? 0

        // Calculate longest streak across the 53-week range
        var longestStreak = 0
        var running = 0
        let totalDaysSpan = calendar.dateComponents([.day], from: gridStart, to: todayStart).day ?? 365
        for offset in 0...max(0, totalDaysSpan) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: gridStart) else { continue }
            let key = isoFormatter.string(from: day)
            if (dailyTotals[key] ?? 0) > 0 {
                running += 1
                longestStreak = max(longestStreak, running)
            } else {
                running = 0
            }
        }

        // Calculate current streak (counting back from today, or yesterday if today is 0)
        var currentStreak = 0
        var cursor = todayStart
        if (dailyTotals[isoFormatter.string(from: cursor)] ?? 0) == 0 {
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
        }
        while cursor >= gridStart {
            let key = isoFormatter.string(from: cursor)
            if (dailyTotals[key] ?? 0) > 0 {
                currentStreak += 1
                guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }

        let grandTotal = max(1, totalCommits)
        let repoActivity = repoMeta
            .compactMap { meta -> RepoActivityStat? in
                let count = repoTotals[meta.name] ?? 0
                guard count > 0 else { return nil }
                return RepoActivityStat(
                    id: meta.id,
                    name: meta.name,
                    accentIndex: meta.accentIndex,
                    commitCount: count,
                    share: Double(count) / Double(grandTotal)
                )
            }
            .sorted { $0.commitCount > $1.commitCount }

        return StatsSnapshot(
            totalCommits: totalCommits,
            todayCommits: todayCommits,
            weekCommits: weekCommits,
            activeDays: activeDays,
            activeRepoCount: repoActivity.count,
            currentStreak: currentStreak,
            longestStreak: longestStreak,
            weeks: weeks,
            weeklyTrend: weeklyTrend,
            repoActivity: repoActivity,
            authors: authors,
            hotFiles: hotFiles,
            generatedAt: Date()
        )
    }

    static func loadGlobalStats(for repositories: [SavedRepository]) async -> StatsSnapshot {
        let validRepos = repositories.filter { GitService.isGitRepository(at: $0.path) }
        guard !validRepos.isEmpty else { return .empty }

        let maxConcurrency = 6
        var dailyRepoCounts: [String: [String: Int]] = [:]

        await withTaskGroup(of: (String, [String: Int]).self) { group in
            var iterator = validRepos.makeIterator()
            var running = 0

            func enqueueNext() {
                if let repo = iterator.next() {
                    running += 1
                    group.addTask {
                        let counts = await fetchDailyCounts(at: repo.path)
                        return (repo.name, counts)
                    }
                }
            }

            while running < maxConcurrency {
                let prev = running
                enqueueNext()
                if running == prev { break }
            }

            while let (repoName, counts) = await group.next() {
                running -= 1
                for (dateKey, count) in counts {
                    dailyRepoCounts[dateKey, default: [:]][repoName, default: 0] += count
                }
                enqueueNext()
            }
        }

        let meta = validRepos.map { ($0.id, $0.name, $0.accentIndex) }
        return buildStatsSnapshot(dailyRepoCounts: dailyRepoCounts, repoMeta: meta)
    }

    static func loadSingleRepoStats(for repo: SavedRepository) async -> StatsSnapshot {
        guard GitService.isGitRepository(at: repo.path) else { return .empty }

        async let countsTask = fetchDailyCounts(at: repo.path)
        async let authorsTask = fetchAuthors(at: repo.path)
        async let hotFilesTask = fetchHotFiles(at: repo.path)

        let counts = await countsTask
        let authors = await authorsTask
        let hotFiles = await hotFilesTask

        var dailyRepoCounts: [String: [String: Int]] = [:]
        for (dateKey, count) in counts {
            dailyRepoCounts[dateKey] = [repo.name: count]
        }

        return buildStatsSnapshot(
            dailyRepoCounts: dailyRepoCounts,
            repoMeta: [(repo.id, repo.name, repo.accentIndex)],
            authors: authors,
            hotFiles: hotFiles
        )
    }

    private static func fetchDailyCounts(at path: String) async -> [String: Int] {
        guard let result = try? await GitRunner.shared.run(
            args: ["log", "--all", "--since=375 days ago", "--format=%ad", "--date=short"],
            in: path,
            allowFailure: true
        ), result.succeeded else {
            return [:]
        }

        var counts: [String: Int] = [:]
        for line in result.stdout.split(separator: "\n") {
            let key = line.trimmingCharacters(in: .whitespaces)
            if key.count == 10 {
                counts[key, default: 0] += 1
            }
        }
        return counts
    }

    private static func fetchAuthors(at path: String) async -> [AuthorStat] {
        guard let result = try? await GitRunner.shared.run(
            args: ["shortlog", "-sn", "--all", "--no-merges"],
            in: path,
            allowFailure: true
        ), result.succeeded else {
            return []
        }

        var entries: [(String, Int)] = []
        for line in result.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, let count = Int(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
            entries.append((parts[1], count))
        }
        let total = max(1, entries.reduce(0) { $0 + $1.1 })
        return entries.prefix(8).map { name, count in
            AuthorStat(name: name, commitCount: count, share: Double(count) / Double(total))
        }
    }

    private static func fetchHotFiles(at path: String) async -> [HotFileStat] {
        guard let result = try? await GitRunner.shared.run(
            args: ["log", "-n", "300", "--name-only", "--format="],
            in: path,
            allowFailure: true
        ), result.succeeded else {
            return []
        }

        var counts: [String: Int] = [:]
        for line in result.stdout.split(separator: "\n") {
            let file = line.trimmingCharacters(in: .whitespaces)
            guard !file.isEmpty else { continue }
            counts[file, default: 0] += 1
        }
        return counts
            .sorted { $0.value > $1.value }
            .prefix(12)
            .map { HotFileStat(path: $0.key, changeCount: $0.value) }
    }
}
