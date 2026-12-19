import TLAPlusSyntax
import SwiftTLA

extension TLAModuleSource.Section {
    static func definition(_ name: String, parameters: [String] = [], body: TLAExpressionSource) throws -> Self {
        if parameters.isEmpty {
            return try RenderedSpecificationDefinition.definition(named: name, predicates: [body])
        }
        return .declaration("\(name)(\(parameters.joined(separator: ", "))) == \(body.expression)")
    }

    /// An authored sole Next already supplies its definition.
    static func next(invocations: [TLAExpressionSource]) throws -> Self? {
        if invocations.count == 1, invocations[0].expression.referenceName == "Next" {
            return nil
        }
        return try RenderedSpecificationDefinition.definition(named: "Next", predicates: invocations, junction: .or)
    }
}

struct RenderedSpecificationDefinition: Sendable, Equatable {
    let name: String
    let frame: [String]
    let fairness: [TLAExpressionSource]

    func source(named name: String? = nil, startingWith initial: String = "Init") throws -> TLAModuleSource.Section {
        let variables = frame.count == 1 ? frame[0] : "<<\(frame.joined(separator: ", "))>>"
        let stuttering = try TLAExpressionSource.assembled("[][Next]_\(raw: variables)")
        return try Self.definition(named: name ?? self.name, predicates: [.reference(initial), stuttering] + fairness)
    }

    static func initialization(named name: String = "Init",
                               predicates: [TLAExpressionSource]) throws -> TLAModuleSource.Section {
        try definition(named: name, predicates: predicates)
    }

    static func definition(named name: String, predicates: [TLAExpressionSource],
                           junction: TLAInfixOperator = .and) throws -> TLAModuleSource.Section {
        guard TLAModuleSource.syntaxIdentifier(name) != nil else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                path: "definitions.\(name)", expected: "an unreserved TLA+ identifier", actual: name,
                nextSafeAction: "Choose a valid formal definition name.")
        }
        let section: (String) -> TLAModuleSource.Section = { .declaration($0) }
        switch predicates.count {
        case 0: return section("\(name) == \(junction == .and ? "TRUE" : "FALSE")")
        case 1: return section("\(name) == \(predicates[0])")
        default: return section((["\(name) =="] + predicates.map { "  \(junction.rawValue) \($0)" }).joined(separator: "\n"))
        }
    }
}
