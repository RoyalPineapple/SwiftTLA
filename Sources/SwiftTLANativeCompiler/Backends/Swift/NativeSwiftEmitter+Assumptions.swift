import SwiftSyntax
import SwiftTLA

extension NativeSwiftEmitter {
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
        let parameterCall = configured ? "configuration: configuration" : ""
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
        let scenarios = try program.behavior.validationScenarios.map { scenario -> String in
            guard scenario.checks.isEmpty, !scenario.checkDeadlock,
                  scenario.expectations.isEmpty, scenario.deadlockExpectation == nil else {
                throw unsupported("assumption-only validation cannot select state or deadlock checks")
            }
            let bindings = try program.layout.parameters.map { parameter -> String in
                guard let value = scenario.bindings[parameter.binder] else {
                    throw unsupported("missing assumption scenario binding: \(parameter.reference.name)")
                }
                let field = parameter.reference.name
                let native = try expression(value, state: "")
                let authored = try authoredConfigurationValue(native, field: field, type: program.bindingTypes[parameter.binder]!)
                return "\(field): \(authored)"
            }.joined(separator: ", ")
            return "ValidationScenario(name: \(String(reflecting: scenario.name)), displayName: \(String(reflecting: scenario.displayLabel ?? scenario.name))\(configured ? ", configuration: try Configuration(\(bindings))" : ""))"
        }
        let catalog = scenarios.isEmpty ? "" : """
        public static func validationScenarios() throws -> [ValidationScenario] {
            [\(scenarios.joined(separator: ",\n"))]
        }
        """
        declarations += try fragments.declarations("""
        public struct ValidationScenario: AssumptionValidationScenario {
            public var modelDeclarationName: String { \(String(reflecting: model.typeName)) }
            public var compilationIdentity: String { \(String(reflecting: program.identity.value)) }
            public func formalParameters() throws -> SwiftTLA.TLAStateProjection {
                try \(configured ? "configuration.formalParameters()" : "SwiftTLA._nativeFormalProjection([])")
            }
            public init(name: String, displayName: String? = nil\(configured ? ", configuration: Configuration" : "")) {
                self.name = name
                self.displayName = displayName ?? name
                \(configured ? "self.configuration = configuration" : "")
            }
            public let name: \(nativeStringType)
            public let displayName: \(nativeStringType)
            \(configured ? "public let configuration: Configuration" : "")
            public func evaluateAssumptions() throws -> AssumptionEvaluation {
                try \(model.machineTypeName).evaluateAssumptions(\(parameterCall))
            }
        }
        \(catalog)
        """)
        declarations += try sharedHelperDeclarations()
        return declarations
    }
}
