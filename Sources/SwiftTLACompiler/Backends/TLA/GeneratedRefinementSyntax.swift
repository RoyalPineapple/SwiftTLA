import TLAPlusSyntax
import SwiftTLA

extension TLAExpressionSource {
    /// Group each substitution once. The action frame uses these same operands
    /// in target declaration order, independent of WITH's sorted parameter order.
    func refinementOperand() throws -> Self {
        if let operand = try TLAModuleSource.Section.substitutionExpression(self) {
            return .assembled("(\(operand))")
        }
        // External mappings can include opaque TLA fragments with trailing trivia.
        return .text("(\(self))")
    }
}

extension TLAModuleSource.Section {
    func initialAndNextRefinement(_ name: String, through alias: String,
                                  targetVariables: [String], bindings: [String: TLAExpressionSource]) throws -> Self {
        guard TLAModuleSource.syntaxIdentifier(name) != nil else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                path: "refinements.\(name)", expected: "a valid formal definition name",
                actual: name, nextSafeAction: "Use a name that can declare a formal refinement.")
        }
        let variables = Set(targetVariables)
        let complete = !variables.isEmpty && variables.count == targetVariables.count
            && variables == Set(bindings.keys) && targetVariables.allSatisfy(isTLADeclarationName)
        // Hidden control must stay in the target frame if the mapping covers only user fields.
        let mapped = complete ? targetVariables.compactMap { bindings[$0] } : []
        // Raw external substitutions can preserve source outside the syntax tree.
        let target = instanceAlias ?? alias
        let contents: String
        switch mapped.count {
        case 0: contents = "\(target)!vars"
        case 1: contents = mapped[0].description
        default: contents = "<<\(mapped.map(\.description).joined(separator: ", "))>>"
        }
        return .declaration("\(name) == \(target)!Init /\\ [][\(target)!Next]_\(contents)")
    }
}
