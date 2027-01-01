import SwiftTLA
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name

/// A claim the generated machine reports: a case of its `Property` enum.
struct ModelProperty: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// An `@Invariant` of one state.
        case invariant
        /// An `assert` inside a step. The check runs the step and asks whether it failed.
        case assertion
        case reachable
        /// A `@Temporal` claim, a temporal mark on a property, or an `@Invariant` that reads `previous`.
        case temporal
        case refinement
    }

    /// The name the author declared: the `@TLAName`, or else the Swift name. An assertion has no declaration; it takes
    /// the name the check numbers it by (`CompilerAssertionName`).
    let name: String
    let kind: Kind
    /// The name TLC reports it by in the exported module.
    let formalName: String
    /// The name a report shows: the `@TLAName(label:)`, or else `name`.
    let displayName: String
    /// The case of the generated `Property` enum.
    let identifier: String
    /// The checked `@Temporal` claim or temporal mark, for a temporal claim that is one. An `@Invariant` that reads
    /// `previous` has none: it is a claim about every move.
    let temporal: Model.Temporal?

    /// Checked in each state the search reaches, as an invariant is.
    var isStateInvariant: Bool { kind == .invariant || kind == .assertion }
}

extension MacroCompilation {
    /// The claims the machine reports, in the order of its `Property` enum: invariants, then the assertions of process
    /// turns and of `@Action` steps, then reachable claims, temporal claims and refinements. A holder's claims are the
    /// system's, which reports them itself: its own part reports only the assertions of its turns.
    func properties() -> [ModelProperty] {
        let entries = surface.isOwnPart ? turnAssertions
            : claims(.invariant) + turnAssertions + stepAssertions + claims(.reachable) + temporalClaims + refinements
        let identifiers = GeneratedMachineAPI.generatedIdentifiers(entries.map(\.name), fallback: "property")
        return zip(entries, identifiers).map { entry, identifier in
            ModelProperty(name: entry.name, kind: entry.kind, formalName: entry.formalName,
                displayName: surface.claimDisplayLabels[entry.name] ?? entry.name, identifier: identifier,
                temporal: entry.temporal)
        }
    }

    private typealias Entry = (name: String, kind: ModelProperty.Kind, formalName: String, temporal: Model.Temporal?)

    private func authored(_ name: Name) -> String { name.tla ?? name.unescapedSwift }

    /// The positions in `checked.claims` of the author's own claims with `role`.
    private func authoredClaims(_ role: Model.Claim.Role) -> [Int] {
        checked.claims.indices.filter { checked.claims[$0].role == role && checked.claims[$0].origin == .authored }
    }

    private func claimEntry(_ index: Int, _ kind: ModelProperty.Kind) -> Entry {
        (authored(checked.claims[index].name), kind, formalNames.claims[index].text, nil)
    }

    private func claims(_ role: Model.Claim.Role) -> [Entry] {
        authoredClaims(role).map { claimEntry($0, role == .reachable ? .reachable : .invariant) }
    }

    /// An assertion has no declaration: it is named, in the check and in the export, by its place.
    private func assertion(_ name: String) -> Entry { (name, .assertion, name, nil) }

    /// The assertions of process turns, numbered across the processes in reading order.
    private var turnAssertions: [Entry] {
        let count = (surface.authoredStruct?.processes ?? []).reduce(0) { $0 + ($1.plan?.turnAssertions.count ?? 0) }
        return (0..<count).map { assertion(CompilerAssertionName.algorithm(ordinal: $0)) }
    }

    /// The assertions of each `@Action`, numbered within it in the order its body reaches them.
    private var stepAssertions: [Entry] {
        let turns = Set(checked.processes.flatMap(\.steps))
        return checked.actions.indices.filter { !turns.contains($0) }.flatMap { index in
            let action = checked.actions[index]
            let sites = surface.actionAssertions[action.name.unescapedSwift] ?? []
            return sites.indices.map { assertion(CompilerAssertionName.step(label: authored(action.name), ordinal: $0)) }
        }
    }

    /// `@Temporal` claims, temporal marks and the `@Invariant`s that read `previous`, in the order they are written.
    private var temporalClaims: [Entry] {
        let temporals = zip(checked.temporals, formalNames.temporals).map { temporal, formalName in
            (at: temporal.span, entry: Entry(authored(temporal.name), .temporal, formalName.text, temporal))
        }
        let moves = authoredClaims(.step).map { (at: checked.claims[$0].span, entry: claimEntry($0, .temporal)) }
        return (temporals + moves).sorted { $0.at.utf8.lowerBound < $1.at.utf8.lowerBound }.map(\.entry)
    }

    private var refinements: [Entry] {
        zip(checked.refinements, formalNames.refinements).map { refinement, formalName in
            Entry(authored(refinement.name), .refinement, formalName.text, nil)
        }
    }
}

extension SwiftEmitter {
    /// An array literal of the `Property` cases that `include` selects, in the enum's order.
    func propertyCases(where include: (ModelProperty) -> Bool) -> String {
        "[" + properties.filter(include).map { ".\($0.identifier)" }.joined(separator: ", ") + "]"
    }
}
