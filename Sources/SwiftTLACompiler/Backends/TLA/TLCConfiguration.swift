import TLCParser
import TLCSyntax
import TLAPlusSyntax
import SwiftTLA

extension DirectiveSyntax {
    init(_ kind: DirectiveKind, name: String) throws {
        try self.init(kind, values: [ConfigValueSyntax(identifier: name)])
    }
}

extension ConfigurationSyntax {
    package var completeDirectives: [DirectiveSyntax]? {
        guard diagnostics.isEmpty else { return nil }
        let directives = self.directives
        guard directives.count == children(viewMode: .all).dropLast().count else { return nil }
        return directives
    }
}

struct TLCModuleReplacement: Equatable, Sendable {
    let moduleName: String
    let operatorName: String
    let definitionName: String
}

extension CompiledFormalModuleReplacement {
    func configuration(moduleNames: [String: String] = [:]) -> TLCModuleReplacement {
        .init(moduleName: moduleNames[moduleName] ?? moduleName,
            operatorName: operatorName, definitionName: definitionName)
    }
}

/// The behaviour directive that opens a `.cfg`.
package enum TLCStart: Equatable, Sendable {
    case specification(String)
    case initialAndNext(initial: String, next: String)
    /// The declarations already hold the behaviour directive, as an upstream reference configuration does.
    case declared

    init(behavior: ModelBehavior, specificationName: String) {
        switch behavior {
        case .specification: self = .specification(specificationName)
        case .initialAndNext: self = .initialAndNext(initial: "Init", next: "Next")
        }
    }

    func directives() throws -> [DirectiveSyntax] {
        switch self {
        case .specification(let name): [try .init(.specification, name: name)]
        case .initialAndNext(let initial, let next): [try .init(.initial, name: initial), try .init(.next, name: next)]
        case .declared: []
        }
    }
}

/// TLC directives retained separately so validation can select checks without reparsing output.
/// This is the one writer of `.cfg` text.
package struct TLCConfiguration: Equatable, Sendable {
    package let behavior: ModelBehavior
    package let specificationName: String
    let start: TLCStart
    package let assumptionsOnly: Bool
    package let declarations: [TLCDeclaration]
    package let checkDeadlock: Bool
    package let intrinsicInvariants: [String]
    package let invariants: [String]
    package let reachabilityProperties: [String]
    package let properties: [String]
    package let refinements: [String]
    let initialAndNextRefinements: Set<String>
    package let symmetry: [String]
    /// The symmetry the export derived from the model's key type parameters, which a safety-only selection
    /// takes when it names none.
    package let derivedSymmetry: String?
    package let viewOperators: [String]
    package let view: String?
    package let postconditionOperators: [String]
    package let postcondition: String?

    package init(behavior: ModelBehavior = .specification, specificationName: String = "Spec",
                 assumptionsOnly: Bool = false,
                 declarations: [TLCDeclaration], checkDeadlock: Bool, intrinsicInvariants: [String] = [], invariants: [String],
                 reachabilityProperties: [String] = [], properties: [String], refinements: [String] = [],
                 initialAndNextRefinements: Set<String> = [], symmetry: [String],
                 derivedSymmetry: String? = nil, viewOperators: [String] = [], view: String? = nil,
                 postconditionOperators: [String] = [], postcondition: String? = nil) {
        self.init(start: .init(behavior: behavior, specificationName: specificationName), behavior: behavior,
            specificationName: specificationName, assumptionsOnly: assumptionsOnly, declarations: declarations,
            checkDeadlock: checkDeadlock, intrinsicInvariants: intrinsicInvariants, invariants: invariants,
            reachabilityProperties: reachabilityProperties, properties: properties, refinements: refinements,
            initialAndNextRefinements: initialAndNextRefinements, symmetry: symmetry, derivedSymmetry: derivedSymmetry,
            viewOperators: viewOperators, view: view, postconditionOperators: postconditionOperators, postcondition: postcondition)
    }

    /// A configuration for a module that is not the model's own behaviour: a wrapper module, an obligation, or an
    /// upstream reference module whose declarations carry their own behaviour directive.
    package init(start: TLCStart, declarations: [TLCDeclaration], checkDeadlock: Bool, invariants: [String],
                 properties: [String], symmetry: [String], postcondition: String? = nil) {
        let behavior: ModelBehavior
        if case .initialAndNext = start { behavior = .initialAndNext } else { behavior = .specification }
        let specificationName: String
        if case .specification(let name) = start { specificationName = name } else { specificationName = "Spec" }
        self.init(start: start, behavior: behavior, specificationName: specificationName, assumptionsOnly: false,
            declarations: declarations, checkDeadlock: checkDeadlock, intrinsicInvariants: [], invariants: invariants,
            reachabilityProperties: [], properties: properties, refinements: [], initialAndNextRefinements: [],
            symmetry: symmetry, derivedSymmetry: nil, viewOperators: [], view: nil, postconditionOperators: [],
            postcondition: postcondition)
    }

    private init(start: TLCStart, behavior: ModelBehavior, specificationName: String, assumptionsOnly: Bool,
                 declarations: [TLCDeclaration], checkDeadlock: Bool, intrinsicInvariants: [String], invariants: [String],
                 reachabilityProperties: [String], properties: [String], refinements: [String],
                 initialAndNextRefinements: Set<String>, symmetry: [String], derivedSymmetry: String?,
                 viewOperators: [String], view: String?,
                 postconditionOperators: [String], postcondition: String?) {
        self.start = start
        self.behavior = behavior
        self.specificationName = specificationName
        self.assumptionsOnly = assumptionsOnly
        self.declarations = declarations
        self.checkDeadlock = checkDeadlock
        self.intrinsicInvariants = intrinsicInvariants
        self.invariants = invariants
        self.reachabilityProperties = reachabilityProperties
        self.properties = properties
        self.initialAndNextRefinements = initialAndNextRefinements.intersection(refinements)
        self.refinements = refinements
        self.symmetry = symmetry
        self.derivedSymmetry = derivedSymmetry
        self.viewOperators = viewOperators
        self.view = view
        self.postconditionOperators = postconditionOperators
        self.postcondition = postcondition
    }

    func selecting(
        _ checks: Set<String>, checkDeadlock: Bool, behavior: ModelBehavior? = nil,
        specificationName: String? = nil, initialName: String? = nil) throws -> Self {
        if assumptionsOnly && (!checks.isEmpty || checkDeadlock) {
            throw CompilationDiagnostic(
                code: .unknownReference, stage: .rendering, path: "TLC configuration",
                expected: "no state properties or deadlock check for an assumption-only module",
                actual: "state check selected",
                nextSafeAction: "Evaluate the module assumptions without a state-machine check."
            )
        }
        let unknown = checks.subtracting(invariants + reachabilityProperties + properties + refinements)
        guard unknown.isEmpty else {
            throw CompilationDiagnostic(
                code: .unknownReference, stage: .rendering, path: "TLC configuration",
                expected: "declared invariant or temporal property names",
                actual: unknown.sorted().joined(separator: ", "),
                nextSafeAction: "Select checks declared by this model."
            )
        }
        let selectedBehavior = behavior ?? self.behavior
        let start: TLCStart
        if selectedBehavior == .initialAndNext, let initialName {
            start = .initialAndNext(initial: initialName, next: "Next")
        } else {
            start = behavior == nil && specificationName == nil ? self.start
                : TLCStart(behavior: selectedBehavior, specificationName: specificationName ?? self.specificationName)
        }
        return Self(start: start, behavior: selectedBehavior,
            specificationName: specificationName ?? self.specificationName, assumptionsOnly: assumptionsOnly,
            declarations: declarations, checkDeadlock: checkDeadlock, intrinsicInvariants: intrinsicInvariants,
            invariants: invariants.filter(checks.contains),
            reachabilityProperties: reachabilityProperties.filter(checks.contains),
            properties: properties.filter(checks.contains),
            refinements: refinements.filter(checks.contains), initialAndNextRefinements: initialAndNextRefinements,
            symmetry: symmetry, derivedSymmetry: derivedSymmetry, viewOperators: viewOperators, view: view,
            postconditionOperators: postconditionOperators, postcondition: postcondition)
    }

    /// Selects `name`, or, when it is nil, the derived symmetry if the selected checks are safety-only.
    func selectingSymmetry(_ name: String?) throws -> Self {
        let name = name ?? (supportsSymmetryChecks ? derivedSymmetry : nil)
        if let name {
            guard symmetry.contains(name) else {
                throw CompilationDiagnostic(code: .unsupportedSymmetryReduction, stage: .rendering,
                    path: "symmetry selection", expected: "a declared symmetry over TLC model values",
                    actual: name, nextSafeAction: "Select a model-value permutation or check the unreduced graph.")
            }
            try validateSymmetryChecks()
        }
        return Self(start: start, behavior: behavior, specificationName: specificationName, assumptionsOnly: assumptionsOnly,
            declarations: declarations, checkDeadlock: checkDeadlock, intrinsicInvariants: intrinsicInvariants,
            invariants: invariants, reachabilityProperties: reachabilityProperties,
            properties: properties, refinements: refinements, initialAndNextRefinements: initialAndNextRefinements,
            symmetry: name.map { [$0] } ?? [], derivedSymmetry: derivedSymmetry, viewOperators: viewOperators, view: view,
            postconditionOperators: postconditionOperators, postcondition: postcondition)
    }

    func selectingView(_ name: String?) throws -> Self {
        if let name, !viewOperators.contains(name) {
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                path: "view selection", expected: "a declared view operator", actual: name,
                nextSafeAction: "Select a view declared by this model.")
        }
        return Self(start: start, behavior: behavior, specificationName: specificationName, assumptionsOnly: assumptionsOnly,
            declarations: declarations, checkDeadlock: checkDeadlock, intrinsicInvariants: intrinsicInvariants,
            invariants: invariants, reachabilityProperties: reachabilityProperties,
            properties: properties, refinements: refinements, initialAndNextRefinements: initialAndNextRefinements, symmetry: symmetry,
            derivedSymmetry: derivedSymmetry, viewOperators: viewOperators, view: name,
            postconditionOperators: postconditionOperators, postcondition: postcondition)
    }

    func selectingPostcondition(_ name: String?) throws -> Self {
        if let name, !postconditionOperators.contains(name) {
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                path: "postcondition selection", expected: "a declared postcondition operator", actual: name,
                nextSafeAction: "Select a postcondition declared by this model.")
        }
        return Self(start: start, behavior: behavior, specificationName: specificationName, assumptionsOnly: assumptionsOnly,
            declarations: declarations, checkDeadlock: checkDeadlock, intrinsicInvariants: intrinsicInvariants,
            invariants: invariants, reachabilityProperties: reachabilityProperties,
            properties: properties, refinements: refinements, initialAndNextRefinements: initialAndNextRefinements, symmetry: symmetry,
            derivedSymmetry: derivedSymmetry, viewOperators: viewOperators, view: view,
            postconditionOperators: postconditionOperators, postcondition: name)
    }

    func usesSupportedSymmetryReduction(_ reduction: SymmetryReduction) throws -> Bool {
        guard case .enabled(let maximumPermutationCount) = reduction else { return false }
        guard maximumPermutationCount > 0 else {
            throw CompilationDiagnostic(code: .unsupportedSymmetryReduction, stage: .rendering,
                path: "symmetryReduction", expected: "a positive permutation limit",
                actual: "\(maximumPermutationCount)", nextSafeAction: "Use a positive permutation limit.")
        }
        guard !symmetry.isEmpty else {
            throw CompilationDiagnostic(code: .unsupportedSymmetryReduction, stage: .rendering,
                path: "symmetryReduction", expected: "a declared symmetry over TLC model values",
                actual: "no supported symmetry operator", nextSafeAction: "Declare model-value permutations or disable symmetry reduction.")
        }
        try validateSymmetryChecks()
        return true
    }

    var supportsSymmetryChecks: Bool {
        properties.isEmpty && initialAndNextRefinements.isSuperset(of: refinements)
    }

    private func validateSymmetryChecks() throws {
        guard supportsSymmetryChecks else {
            throw CompilationDiagnostic(code: .unsupportedSymmetryReduction, stage: .rendering,
                path: "symmetryReduction", expected: "safety-only selected checks",
                actual: "temporal or refinement properties selected",
                nextSafeAction: "Run those checks on the complete, unreduced graph.")
        }
    }

    func includingIntrinsicInvariant(_ name: String?) -> Self {
        guard let name else { return self }
        return Self(start: start, behavior: behavior, specificationName: specificationName, assumptionsOnly: assumptionsOnly,
            declarations: declarations, checkDeadlock: checkDeadlock,
            intrinsicInvariants: intrinsicInvariants + [name], invariants: invariants,
            reachabilityProperties: reachabilityProperties, properties: properties,
            refinements: refinements, initialAndNextRefinements: initialAndNextRefinements, symmetry: symmetry,
            derivedSymmetry: derivedSymmetry, viewOperators: viewOperators, view: view,
            postconditionOperators: postconditionOperators, postcondition: postcondition)
    }

    package func render(usesSymmetryReduction: Bool) throws -> String {
        var sections: [String] = []
        var directives: [DirectiveSyntax] = []
        var pending: Trivia = []
        var external: [String] = []

        func append(_ directive: DirectiveSyntax) throws {
            directives.append(try directive.withLeadingTrivia(pending))
            pending = .newline
        }
        func append(_ kind: DirectiveKind, name: String) throws {
            try append(DirectiveSyntax(kind, name: name))
        }
        func writeTypedSection() throws {
            sections.append(try ConfigurationSyntax(reusing: directives, endOfFileTrivia: pending).description)
            directives.removeAll(keepingCapacity: true)
            pending = []
        }
        func appendExternal() throws {
            guard !external.isEmpty else { return }
            let source = external.joined(separator: "\n") + "\n"
            external.removeAll(keepingCapacity: true)
            let parsed = TLCParser.Parser.parse(source: source)
            // These declarations come from the reference tool. Keep unsupported directive
            // grammar at that boundary, with the original spacing and order.
            guard let imported = parsed.completeDirectives else {
                try writeTypedSection()
                sections.append(source)
                return
            }
            if let first = imported.first {
                directives.append(try first.withLeadingTrivia(pending + first.keyword.leadingTriviaPieces))
                directives.append(contentsOf: imported.dropFirst())
                pending = parsed.endOfFileToken.leadingTriviaPieces
            } else {
                pending += parsed.endOfFileToken.leadingTriviaPieces
            }
        }

        if !assumptionsOnly {
            for directive in try start.directives() { try append(directive) }
            try append(DirectiveSyntax(.checkDeadlock, values: [.init(boolean: checkDeadlock)]))
        }
        for declaration in declarations {
            if case .external(let line) = declaration {
                external.append(line)
            } else {
                try appendExternal()
                try append(declaration.directive())
            }
        }
        try appendExternal()
        if !assumptionsOnly {
            for name in intrinsicInvariants + invariants + reachabilityProperties { try append(.invariant, name: name) }
            for name in properties + refinements { try append(.property, name: name) }
            // TLC cannot soundly check liveness on a symmetry-reduced graph.
            if usesSymmetryReduction && supportsSymmetryChecks {
                for name in symmetry { try append(.symmetry, name: name) }
            }
            if let view { try append(.view, name: view) }
            if let postcondition { try append(.postcondition, name: postcondition) }
        }
        try writeTypedSection()
        return sections.joined()
    }
}
