import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
@testable import SwiftTLA
import SwiftTLAExport

@Suite("Compiler pipeline canonicalization")
struct CompilerPipelineCanonicalizationTests {
    @Test("Three nested array predicates retain distinct binders and their operand order")
    func nestedArrayPredicatesHaveDistinctRenderedBinders() throws {
        let model = try checkedModel(source: """
            @TLAModel
            struct NestedArrayPredicates {
                private(set) var flag: Bool = false

                @Action mutating func toggle() {
                    flag = !flag
                }

                @Invariant var safe: Bool {
                    [false, true].allSatisfy { first in
                        [false, true].allSatisfy { second in
                            [false, true].allSatisfy { third in
                                flag || ((first && second && third) == (third && second && first))
                            }
                        }
                    }
                }
            }
            """, declaration: "NestedArrayPredicates")
        let module = try model.exported().tla
        #expect(module.contains("safe == \\A first \\in {FALSE, TRUE} : \\A second \\in {FALSE, TRUE} : "
            + "\\A third \\in {FALSE, TRUE} : flag \\/ (first /\\ second /\\ third) = (third /\\ second /\\ first)"))
    }

    @Test("macro compilation uses the explicit formal module name")
    func macroUsesExplicitFormalModuleName() throws {
        let compilation = try compiledFixture(CompilerPipelineExplicitFormalNameModel.self, in: "CompilerPipelineModels.swift")
        let repeated = try compiledFixture(CompilerPipelineExplicitFormalNameModel.self, in: "CompilerPipelineModels.swift")
        let rendered = try CheckedTurn(model: CompilerPipelineExplicitFormalNameModel.self, in: "CompilerPipelineModels.swift").bundle

        #expect(rendered.root.name == "CompilerPipelineExplicitFormalName")
        #expect(try generatedIdentity(of: compilation) == generatedIdentity(of: repeated))
    }

    @Test("a process model reaches generated execution through one identity")
    func scopedAlgorithmMatchesGeneratedExecution() throws {
        let model = try compiledFixture(CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift")
        let repeatedModel = try compiledFixture(CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift")
        let compilation = try generatedIdentity(of: model)
        let repeated = try generatedIdentity(of: repeatedModel)
        let rendered = try CheckedTurn(model: CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift").bundle
        let repeatedRendered = try CheckedTurn(model: CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift").bundle
        #expect(rendered.tla.contains("increment =="))
        var machine = CompilerPipelineAlgorithmModel()
        let transitionBefore = machine
        try machine._step(.increment)

        #expect(repeated == compilation)
        #expect(rendered == repeatedRendered)
        #expect(transitionBefore.count == 0)
        #expect(machine.count == 1)
    }

    @Test("macro-generated consumers and rendering retain the compiled identity")
    func macroGeneratedConsumersUseCompiledPayload() throws {
        let model = try compiledFixture(CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift")
        let repeatedModel = try compiledFixture(CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift")
        let compilation = try generatedIdentity(of: model)
        let repeated = try generatedIdentity(of: repeatedModel)
        let rendered = try CheckedTurn(model: CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift").bundle
        let repeatedRendered = try CheckedTurn(model: CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift").bundle
        #expect(rendered.tla.contains("increment =="))

        #expect(repeated == compilation)
        #expect(rendered == repeatedRendered)
    }

    @Test("checking preserves each typed variable initialization form")
    func specMacroRetainsInitializationForms() throws {
        let machines = try CompilerPipelineInitializationModel.initialMachines()
        #expect(Set(machines.map(\.choice)) == [1, 2])
        #expect(machines.allSatisfy { $0.seed == 0 && $0.computed == 1 })
        let checked = try CheckedTurn(model: CompilerPipelineInitializationModel.self, in: "CompilerPipelineModels.swift").checked
        let fields = Dictionary(uniqueKeysWithValues: checked.fields.map { ($0.name.swift, $0) })
        #expect(checked.fields.allSatisfy { $0.type == .int })
        guard case .value(let seed)? = fields["seed"]?.start,
              case .value(let computed)? = fields["computed"]?.start,
              case .anyOf(let choice)? = fields["choice"]?.start else {
            Issue.record("Expected the literal, computed and membership initializers")
            return
        }
        #expect(seed.kind == .int(0))
        #expect(computed.type == .int)
        #expect(choice.type == .set(.int))
        let first = try generatedIdentity(of: compiledFixture(CompilerPipelineInitializationModel.self, in: "CompilerPipelineModels.swift"))
        let repeated = try generatedIdentity(of: compiledFixture(CompilerPipelineInitializationModel.self, in: "CompilerPipelineModels.swift"))
        #expect(repeated == first)
    }
}
