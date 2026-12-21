import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct AssumptionOnlyValidationTests {
    @Test("configured assumptions produce native verdicts and state-free TLC input")
    func checksConfiguredAssumptionsWithoutState() throws {
        let scenarios = try AssumptionOnlyFixture.scenarios()
        #expect(scenarios.map(\.name) == ["even", "odd"])
        #expect(scenarios.map(\.displayName) == ["Even value", "Odd value"])
        let evaluations = try scenarios.map { try $0.evaluateAssumptions() }
        #expect(evaluations.map(\.satisfied) == [true, false])
        #expect(evaluations.allSatisfy { $0.evaluatedValues.isEmpty })
        for (scenario, limit) in zip(scenarios, [2, 3]) {
            let rendered = try compiledFixture(AssumptionOnlyFixture.self, in: "AssumptionOnlyValidationFixtures.swift").render(validation: scenario)
            #expect(rendered.tlaBundle.cfg == "CONSTANT limit = \(limit)\n")
            #expect(rendered.tlaBundle.tla.contains("ASSUME"))
            #expect(!rendered.tlaBundle.tla.contains("VARIABLES"))
            #expect(!rendered.tlaBundle.tla.contains("Init =="))
        }
        #expect(throws: GeneratedMachineStateDiagnostic.self) {
            try AssumptionOnlyFixture.Configuration(limit: 4)
        }
    }

    @Test("An authored assumption imports TLC for each print operator", arguments: [
        ("TLCComparison.record(limit)", "PrintT(limit)", true),
        (#"TLCComparison.record("limit", returning: limit) == 2"#, #"Print("limit", limit)"#, true),
        (#"message == "PrintT(limit)""#, #""PrintT(limit)""#, false)
    ])
    func derivesTLCImportForAssumption(_ expression: String, _ renderedOperand: String, _ needsTLC: Bool) throws {
        let model = try CompiledModel(source: """
            @TLAModel
            struct PrintedAssumption {
                let limit: Int
                let message: String
                @Assumption var result: Bool { \(expression) }
            }
            """, declarationNamed: "PrintedAssumption")
        #expect(model.program.requiredStandardModules.contains(.tlc) == needsTLC)
        let configuration = try projection([("limit", .int(2)), ("message", .string("PrintT(limit)"))])
        let module = try model.render(configuration: configuration).tlaBundle.root.tla
        let extends = try #require(module.split(separator: "\n").first { $0.hasPrefix("EXTENDS ") })
        let imports = extends.split(whereSeparator: { $0 == "," || $0.isWhitespace }).dropFirst()
        #expect(imports.filter { $0 == "TLC" }.count == (needsTLC ? 1 : 0))
        #expect(module.split(separator: "\n").contains {
            $0.hasPrefix("ASSUME ") && $0.contains(renderedOperand)
        })
    }

    @Test("PrintT records only the branch evaluated by a configured assumption")
    func recordsAssumptionValuesAtEvaluationSite() throws {
        let scenarios = try PrintedAssumptionFixture.scenarios()
        #expect(scenarios.map(\.name) == ["solution", "fallback"])
        let results = try scenarios.map { try $0.evaluateAssumptions() }
        #expect(results.map(\.satisfied) == [true, true])
        #expect(results.map(\.prints) == [[.value(.int(2))], [.returning(.string("No solution"), .int(3))]])
        let model = try compiledFixture(PrintedAssumptionFixture.self, in: "AssumptionOnlyValidationFixtures.swift")
        #expect(try model.render(validation: scenarios[0]).tlaBundle.tla.contains("PrintT("))
    }
}
