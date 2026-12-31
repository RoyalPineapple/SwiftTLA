import Foundation

extension LinkedArchive {
    /// One validation and one canonical numbering per immutable table. Every
    /// installation uses that same evidence, including the receipt and enclosing scope.
    struct Validated: Sendable {
        let archive: LinkedArchive
        let projections: [TLAStateProjection]
        let data: Data
        let classes: [Int]

        fileprivate init(_ archive: LinkedArchive, projections: [TLAStateProjection]) throws {
            self.archive = archive
            self.projections = projections
            let canonical = try archive.canonicalBehavior()
            data = canonical.data
            classes = canonical.classes
        }
    }

    /// Rebinding needs the reachable order only until every row is checked.
    func validated() throws -> (evidence: Validated, order: [Int]) {
        let (keys, order) = try validatedProjections()
        return (try Validated(self, projections: keys), order)
    }

    /// Canonical serialization of the already validated, minimal local quotient.
    /// Refinement here orders distinct rows. It never installs or changes a mapping.
    private func canonicalBehavior() throws -> (data: Data, classes: [Int]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let count = Set(mapping).count
        var witnesses: [Int: BehaviorRow] = [:]
        for (index, row) in rows.enumerated() where witnesses[mapping[index]] == nil {
            let arcs = try row.edges.map {
                BehaviorArc(label: try encoder.encode($0.label), target: mapping[$0.target])
            }
            witnesses[mapping[index]] = .init(observation: try encoder.encode(row.observation), arcs: arcs)
        }
        let quotient = (0..<count).compactMap { witnesses[$0] }
        guard quotient.count == count else { throw LinkedPlanError.invalid }
        var numbering = try Self.number(quotient.map(\.observation))
        while Set(numbering).count < count {
            try LaneCancellation.check()
            let profiles = try quotient.enumerated().map { index, row in
                let profile = BehaviorProfile(previous: numbering[index], arcs: row.remap(numbering).arcs)
                return try encoder.encode(profile)
            }
            let next = try Self.number(profiles)
            guard Set(next).count > Set(numbering).count else { throw LinkedPlanError.unsupported }
            numbering = next
        }
        let ordered = quotient.indices.sorted { numbering[$0] < numbering[$1] }
        let canonical = Behavior(
            version: 1,
            starts: Set(starts.map { numbering[mapping[$0]] }).sorted(),
            rows: ordered.map { quotient[$0].remap(numbering) }
        )
        return (try encoder.encode(canonical), mapping.map { numbering[$0] })
    }

    private static func number(_ values: [Data]) throws -> [Int] {
        let distinct = Set(values).sorted { $0.lexicographicallyPrecedes($1) }
        let indices = Dictionary(uniqueKeysWithValues: distinct.enumerated().map { ($0.element, $0.offset) })
        return try values.map {
            guard let index = indices[$0] else { throw LinkedPlanError.invalid }
            return index
        }
    }

    private struct Behavior: Encodable {
        let version: Int
        let starts: [Int]
        let rows: [BehaviorRow]
    }

    private struct BehaviorProfile: Encodable {
        let previous: Int
        let arcs: [BehaviorArc]
    }

    private struct BehaviorRow: Encodable {
        let observation: Data
        let arcs: [BehaviorArc]

        func remap(_ numbering: [Int]) -> Self {
            let projected = Set(arcs.map { BehaviorArc(label: $0.label, target: numbering[$0.target]) })
            let ordered = projected.sorted { left, right in
                if left.label != right.label { return left.label.lexicographicallyPrecedes(right.label) }
                return left.target < right.target
            }
            return .init(observation: observation, arcs: ordered)
        }
    }

    private struct BehaviorArc: Encodable, Hashable {
        let label: Data
        let target: Int
    }
}
