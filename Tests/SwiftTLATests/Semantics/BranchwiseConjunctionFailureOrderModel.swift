@testable import SwiftTLA
@testable import SwiftTLACompiler

enum BranchwiseConjunctionFailureFixture {
    static let modelName = "BranchwiseConjunctionFailureOrderModel"

    static func compile(beforeChoice: [AlgorithmStatementModel] = [], beforeFirstArm: [AlgorithmStatementModel] = []) throws -> MacroCompilation {
        let selection = PropertyReference(name: "SelectionFloor")
        let result = PropertyReference(name: "ResultNonnegative")
        var spec = TLASpec(name: modelName, variables: [
            .init(name: "divisor", initialization: .memberOf(.integerRange(.int(0), .int(1))), origin: .source),
            .init(name: "modulus", initialization: .memberOf(.setLiteral([-1, 0, 1, 2].map(StateExpr.int))), origin: .source),
            .init(name: "selected", initial: .int(-1)),
            .init(name: "result", initial: .int(0))
        ], actions: [], invariants: [
            .init(name: selection.name, body: .greaterOrEqual(.variable("selected"), .int(-1)), reference: selection),
            .init(name: result.name, body: .greaterOrEqual(.variable("result"), .int(0)), reference: result),
            .init(name: "DivisorNonnegative", body: .greaterOrEqual(.variable("divisor"), .int(0)))
        ])
        var validation = ValidationDeclaration(name: "Selected", bindings: [])
        validation.propertySelections = [[selection, result]]
        validation.deadlockSelections = [false]
        spec.validationScenarios = [validation]
        let statements: [AlgorithmStatementModel] = beforeChoice + [
            .either(beforeFirstArm + [.set(target: .root("selected"), value: .int(0))], [
                .set(target: .root("selected"), value: .modulo(.int(1), .variable("modulus")))
            ]),
            .set(target: .root("result"), value: .integerDivide(.int(1), .variable("divisor")))
        ]
        spec.sourceAtomicSteps = [.init(model: .init(label: .init(name: "pick"), statements: statements))]
        let program = try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
        var surface = GeneratedSurface(typeName: modelName)
        surface.namespace = true
        return try MacroCompilation(program: program, surface: surface)
    }

    static func generatedSource(_ compilation: MacroCompilation) throws -> String {
        let members = try SwiftBackend.members(for: compilation).map(\.description).joined(separator: "\n")
        return "import SwiftTLA\nenum \(modelName) {\n\(members)\n}\n"
    }
}
