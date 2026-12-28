import Foundation

struct GraphEdge: Hashable, Sendable {
    let fromLane: Int
    let toLane: Int
    let colorIndex: Int
}

struct CommitGraphRow: Identifiable, Hashable, Sendable {
    var id: String { commit.hash }
    let commit: GitCommit
    let lane: Int
    let colorIndex: Int
    /// Edges coming down from the top border of this row into the commit node.
    let incomingEdges: [GraphEdge]
    /// Edges going from the commit node (or split lanes) to the bottom border of this row.
    let outgoingEdges: [GraphEdge]
    /// Straight pass-through lanes that continue unbroken from top to bottom.
    let passThroughEdges: [GraphEdge]
    let maxLaneCount: Int
}

enum CommitGraphLayout {
    static func build(commits: [GitCommit]) -> [CommitGraphRow] {
        // Active lane slots hold the commit hash expected next on that lane.
        var activeLanes: [String?] = []
        var laneColors: [Int] = []
        var nextColor = 0
        var rows: [CommitGraphRow] = []
        rows.reserveCapacity(commits.count)

        func allocateColor() -> Int {
            let color = nextColor % 8
            nextColor += 1
            return color
        }

        func ensureColor(for lane: Int) -> Int {
            while laneColors.count <= lane {
                laneColors.append(allocateColor())
            }
            return laneColors[lane]
        }

        func findFreeLane() -> Int {
            if let idx = activeLanes.firstIndex(where: { $0 == nil }) {
                return idx
            }
            activeLanes.append(nil)
            laneColors.append(allocateColor())
            return activeLanes.count - 1
        }

        for commit in commits {
            var incoming: [GraphEdge] = []
            var outgoing: [GraphEdge] = []
            var passThrough: [GraphEdge] = []

            let matchingLanes = activeLanes.enumerated().compactMap { $0.element == commit.hash ? $0.offset : nil }
            let commitLane: Int
            let commitColor: Int

            if let firstLane = matchingLanes.first {
                commitLane = firstLane
                commitColor = ensureColor(for: firstLane)
                for mLane in matchingLanes {
                    incoming.append(GraphEdge(fromLane: mLane, toLane: commitLane, colorIndex: ensureColor(for: mLane)))
                    activeLanes[mLane] = nil
                }
            } else {
                commitLane = findFreeLane()
                commitColor = ensureColor(for: commitLane)
                laneColors[commitLane] = commitColor
            }

            // Record lanes that simply pass straight through this row.
            for (idx, hash) in activeLanes.enumerated() where hash != nil && idx != commitLane {
                passThrough.append(GraphEdge(fromLane: idx, toLane: idx, colorIndex: ensureColor(for: idx)))
            }

            // Assign outgoing edges to parent commits.
            if let firstParent = commit.parents.first {
                if let existingLane = activeLanes.firstIndex(of: firstParent) {
                    outgoing.append(GraphEdge(fromLane: commitLane, toLane: existingLane, colorIndex: commitColor))
                } else {
                    activeLanes[commitLane] = firstParent
                    laneColors[commitLane] = commitColor
                    outgoing.append(GraphEdge(fromLane: commitLane, toLane: commitLane, colorIndex: commitColor))
                }

                for additionalParent in commit.parents.dropFirst() {
                    if let existingLane = activeLanes.firstIndex(of: additionalParent) {
                        outgoing.append(GraphEdge(fromLane: commitLane, toLane: existingLane, colorIndex: ensureColor(for: existingLane)))
                    } else {
                        let newLane = findFreeLane()
                        let newColor = allocateColor()
                        activeLanes[newLane] = additionalParent
                        laneColors[newLane] = newColor
                        outgoing.append(GraphEdge(fromLane: commitLane, toLane: newLane, colorIndex: newColor))
                    }
                }
            }

            // Trim trailing empty lanes so width shrinks back down cleanly.
            let maxInRow = max(
                commitLane + 1,
                activeLanes.lastIndex(where: { $0 != nil }).map { $0 + 1 } ?? 1,
                incoming.map { max($0.fromLane, $0.toLane) + 1 }.max() ?? 1,
                outgoing.map { max($0.fromLane, $0.toLane) + 1 }.max() ?? 1
            )

            while activeLanes.last == nil && !activeLanes.isEmpty {
                activeLanes.removeLast()
                if !laneColors.isEmpty {
                    laneColors.removeLast()
                }
            }

            rows.append(CommitGraphRow(
                commit: commit,
                lane: commitLane,
                colorIndex: commitColor,
                incomingEdges: incoming,
                outgoingEdges: outgoing,
                passThroughEdges: passThrough,
                maxLaneCount: maxInRow
            ))
        }

        return rows
    }
}
