import SwiftTLA

/// One evaluation of the assumptions of a module that has no state machine, for the comparison tool.
package struct AssumptionCheck: AssumptionValidationScenario {
    package let name: String
    package let displayName: String
    package let modelDeclarationName: String
    package let compilationIdentity: String
    private let parameters: @Sendable () throws -> TLAStateProjection
    private let evaluate: @Sendable () throws -> AssumptionEvaluation

    package init(_ name: String, label: String? = nil, model: String, compilationIdentity: String,
                 parameters: @escaping @Sendable () throws -> TLAStateProjection = { try .init(validating: []) },
                 evaluate: @escaping @Sendable () throws -> AssumptionEvaluation) {
        self.name = name
        displayName = label ?? name
        modelDeclarationName = model
        self.compilationIdentity = compilationIdentity
        self.parameters = parameters
        self.evaluate = evaluate
    }

    package func formalParameters() throws -> TLAStateProjection { try parameters() }
    package func evaluateAssumptions() throws -> AssumptionEvaluation { try evaluate() }
}
