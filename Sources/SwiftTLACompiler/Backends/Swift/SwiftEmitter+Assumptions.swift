import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    mutating func assumptionMembers() throws -> [DeclSyntax] {
        guard program.layout.variables.isEmpty, program.behavior.actions.isEmpty,
              program.behavior.invariants.isEmpty, program.behavior.reachabilityProperties.isEmpty,
              program.behavior.temporalProperties.isEmpty, program.refinements.isEmpty,
              program.generatedRefinements.isEmpty,
              program.behavior.constraint == nil, program.behavior.fairness.isEmpty,
              let assumption = program.behavior.assume else {
            throw unsupported("assumption-only module with no state, actions, or selected state checks")
        }
        var declarations = try configurationDeclarations(includeStoredConfiguration: false)
        declarations += try valueTypeDeclarations()
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let configured = !program.layout.parameters.isEmpty
        let parameterArgument = configured ? "configuration: Configuration" : ""
        let substitutions = Dictionary(uniqueKeysWithValues: try program.layout.parameters.map { parameter in
            let field = parameter.reference.name
            return (parameter.binder, try nativeConfigurationValue("configuration.`\(field)`",
                field: field, type: program.bindingTypes[parameter.binder]!))
        })
        printTOutputName = "_evaluatedValues"
        defer { printTOutputName = nil }
        let assumptionExpression = try expression(assumption.expression, state: "", substitutions: substitutions)
        var pending = [assumption.expression]
        var recordsOutput = false
        while let candidate = pending.popLast() {
            if candidate.operation == .printT || candidate.operation == .printReturning { recordsOutput = true; break }
            pending.append(contentsOf: candidate.children)
        }
        declarations += try fragments.declarations("""
        public static func evaluateAssumptions(\(parameterArgument)) throws -> AssumptionEvaluation {
            \(recordsOutput ? "var" : "let") _evaluatedValues: [SwiftTLA.AssumptionPrint<SwiftTLA.TLAValue>] = []
            let satisfied = \(assumptionExpression)
            return AssumptionEvaluation(
                satisfied: satisfied,
                prints: _evaluatedValues)
        }
        """)
        guard program.behavior.validationScenarios.isEmpty else {
            throw unsupported("an inline validation scenario of an assumption-only module")
        }
        declarations += try fragments.declarations("""
        public static var _modelDeclarationName: String { \(String(reflecting: model.typeName)) }
        public static var _compilationIdentity: String { \(String(reflecting: program.identity.value)) }
        """)
        declarations += try sharedHelperDeclarations()
        return declarations
    }
}
