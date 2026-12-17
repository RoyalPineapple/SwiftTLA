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
