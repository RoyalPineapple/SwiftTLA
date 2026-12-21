import SwiftTLACheckedModel

/// The operators behind a TLC run. A comparison can select claims without reading the
/// configuration back, or guessing what the writer called an operator.
package struct ExportedConfiguration: Equatable, Sendable {
    package enum Claim: Equatable, Sendable {
        case invariant
        case reachable(probe: TLAName)
        case temporal
        case refinement(instance: TLAName, behavior: Model.Refinement.Behavior)
    }

    package enum SelectionError: Error, Equatable {
        case unboundedInitialDomain
        case noStateMachine
        case unknownClaims(Set<TLAName>)
        case unknownProfile(TLAName)
        case unknownView(TLAName)
        case unknownSymmetry(TLAName)
        case primitiveSymmetry(TLAName)
        case symmetryWithLiveness
        case multipleWitnesses
        case witnessWithDeadlockCheck
    }

    package enum Behavior: Sendable { case specification, initialAndNext }

    /// In a graph comparison the first violation identifies one check. The tool
    /// runs the others separately and reruns the graph without checks if needed.
    package enum Search: Sendable { case individual, firstViolation }

    package let specification: TLAName
    package let initial: TLAName
    package let next: TLAName
    package internal(set) var profiles: [TLAName] = []
    package internal(set) var views: [TLAName] = []
    package internal(set) var symmetries: [TLAName]
    package internal(set) var derivedSymmetry: TLAName?
    var primitiveSymmetries: Set<TLAName> = []
    package let checksDeadlock: Bool
    package internal(set) var hasUnboundedInitialDomain = false
    package internal(set) var assumptionsOnly = false
    package internal(set) var claims: [TLAName: Claim] = [:]
    package internal(set) var constraints: [TLAName] = []
    package internal(set) var actionConstraints: [TLAName] = []
    package internal(set) var invariants: [TLAName] = []
    package internal(set) var properties: [TLAName] = []
    /// A check for a trap in a claim is needed only when evaluating that claim.
    package internal(set) var definedness: [TLAName: TLAName] = [:]

    struct Constant: Equatable, Sendable {
        let name: TLAName
        let value: String?
        var replacement = false
    }
    var constants: [Constant] = []
    private let pools: Set<TLAName>

    init(_ names: Names, checksDeadlock: Bool) {
        pools = Set(names.pools)
        symmetries = names.symmetries
        specification = names.specification
        initial = names.initial
        next = names.next
        self.checksDeadlock = checksDeadlock
    }

    /// The full configuration, and a separate search for each reachability witness.
    var configuration: String { render(.specification, selected: nil, probes: [], deadlock: checksDeadlock) }
    var reachability: [String: String] {
        if hasUnboundedInitialDomain { return [:] }
        var result: [String: String] = [:]
        for (name, claim) in claims {
            if case .reachable(let probe) = claim {
                result[name.text] = render(.specification, selected: nil, probes: [probe], deadlock: false)
            }
        }
        return result
    }

    /// No selected checks means a graph search. Type, action and constraint checks still run.
    package func selecting(
        _ names: Set<TLAName>, checkDeadlock: Bool, behavior: Behavior = .specification, symmetry: TLAName? = nil, view: TLAName? = nil,
        profile: TLAName? = nil, search: Search = .individual
    ) throws(SelectionError) -> String {
        if hasUnboundedInitialDomain { throw .unboundedInitialDomain }
        if assumptionsOnly && (checkDeadlock || !names.isEmpty || profile != nil || symmetry != nil || view != nil) { throw .noStateMachine }
        let unknown = names.subtracting(claims.keys)
        guard unknown.isEmpty else { throw .unknownClaims(unknown) }
        let witnesses = names.compactMap { name -> TLAName? in
            if case .reachable(let probe) = claims[name] { return probe }
            return nil
        }.sorted { $0.text < $1.text }
        if search == .individual {
            guard witnesses.count <= 1 else { throw .multipleWitnesses }
            guard witnesses.isEmpty || !checkDeadlock else { throw .witnessWithDeadlockCheck }
        }
        if let symmetry {
            guard symmetries.contains(symmetry) else { throw .unknownSymmetry(symmetry) }
            guard !primitiveSymmetries.contains(symmetry) else { throw .primitiveSymmetry(symmetry) }
            for name in names {
                switch claims[name] {
                case .temporal, .refinement(_, .specification): throw .symmetryWithLiveness
                default: break
                }
            }
        }
        if let view, !views.contains(view) { throw .unknownView(view) }
        if let profile, behavior != .specification || !profiles.contains(profile) { throw .unknownProfile(profile) }
        return render(behavior, selected: names, probes: witnesses, deadlock: checkDeadlock, symmetry: symmetry, view: view, profile: profile)
    }

    var temporalPartitions: [TLAName: [Partition]] = [:]
    var initialFailure: TLAName?
    var initialFailureRecord: TLAName?
    /// One condition per source assertion, in declaration order, quantified over every input.
    package internal(set) var assertionChecks: [TLAName: [TLAName]] = [:]
    /// Unlike the safety invariant over all inputs, these take the actual arguments of a send.
    package internal(set) var choiceFailures: [TLAName: TLAName] = [:]
    package internal(set) var actionSites: [TLAName: TLAName] = [:]
    package internal(set) var actionBefore: [TLAName: TLAName] = [:]
    package internal(set) var actionSafety: [TLAName: TLAName] = [:]
    package internal(set) var actionFailure: [TLAName: TLAName] = [:]
    var unorderedFailures: Set<TLAName> = []

    var constantLines: [String] {
        var lines: [String] = []
        for constant in constants {
            if let value = constant.value {
                let relation = constant.replacement ? "<-" : "="
                lines.append("CONSTANT \(constant.name.text) \(relation) \(value)")
            } else {
                let request = pools.contains(constant.name) ? "give a set of model values" : "give a value"
                lines.append("\\* CONSTANT \(constant.name.text) = (\(request))")
            }
        }
        return lines
    }

    func render(
        _ behavior: Behavior, selected: Set<TLAName>?, probes: [TLAName], deadlock: Bool, symmetry: TLAName? = nil,
        view: TLAName? = nil, profile: TLAName? = nil, partition: Partition? = nil
    ) -> String {
        func include(_ name: TLAName) -> Bool {
            let owner = definedness[name] ?? name
            return claims[owner] == nil || selected?.contains(owner) != false
        }
        var lines: [String]
        switch behavior {
        case .specification:
            let base = profile ?? specification
            lines = ["SPECIFICATION \((partition?.specifications[base] ?? base).text)"]
        case .initialAndNext: lines = ["INIT \((partition?.initial ?? initial).text)", "NEXT \(next.text)"]
        }
        if assumptionsOnly { lines = [] }
        if hasUnboundedInitialDomain {
            lines = ["\\* TLC cannot enumerate an unbounded domain in Init. Supply a finite domain, such as Array.all(of: values, counts: lengths)."]
        }
        lines += constantLines
        if assumptionsOnly || hasUnboundedInitialDomain { return lines.map { $0 + "\n" }.joined() }
        lines += invariants.filter(include).map { "INVARIANT \($0.text)" }
        lines += properties.filter(include).map { property in
            let chosen = claims[property] == .temporal ? partition?.property ?? property : property
            return "PROPERTY \(chosen.text)"
        }
        lines += constraints.map { "CONSTRAINT \($0.text)" }
        lines += actionConstraints.map { "ACTION_CONSTRAINT \($0.text)" }
        if let symmetry { lines.append("SYMMETRY \(symmetry.text)") }
        if let view { lines.append("VIEW \(view.text)") }
        lines += probes.map { "INVARIANT \($0.text)" }
        lines.append(deadlock ? "CHECK_DEADLOCK TRUE" : "CHECK_DEADLOCK FALSE")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Keep expressions and escaped strings in the TLA+ module. A configuration
/// binds them by operator name instead of asking the CFG parser to read them.
enum TLCConfigurationLiteral {
    static func accepts(_ value: Int) -> Bool {
        (0...1_000_000_000).contains(value)
    }

    static func accepts(_ value: String) -> Bool {
        !value.unicodeScalars.contains { $0 == "\"" || $0 == "\\" || $0.value < 32 }
    }
}
