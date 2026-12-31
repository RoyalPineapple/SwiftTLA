import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
@testable import SwiftTLA
import SwiftTLAExport

@Suite("Compiler pipeline canonicalization")
struct CompilerPipelineCanonicalizationTests {
    @Test("Equal-looking expression occurrences remain distinct while copies keep identity")
    func preservesCompiledExpressionOccurrenceIdentity() throws {
        let row = IRExpr(operation: .value(.integer(7)), resultType: .int, children: [])
        let separate = IRExpr(operation: row.operation, resultType: row.resultType, children: row.children)
        let copy = row
        #expect(row.hasSameOccurrence(as: copy))
        #expect(!row.hasSameOccurrence(as: separate))
        var cache = [row: 10]
        cache[separate] = 20
        #expect(cache.count == 2)
        #expect(cache[copy] == 10)
        #expect(cache[separate] == 20)
    }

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
        let compilation = try compiledFixture(CompilerPipelineExplicitFormalNameModel.self, in: "CompilerPipelineModels.swift").program
        let repeated = try compiledFixture(CompilerPipelineExplicitFormalNameModel.self, in: "CompilerPipelineModels.swift").program

        #expect(compilation.moduleName == "CompilerPipelineExplicitFormalName")
        #expect(compilation.identity == repeated.identity)
    }

    @Test("a process model reaches generated execution through one identity")
    func scopedAlgorithmMatchesGeneratedExecution() throws {
        let model = try compiledFixture(CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift")
        let repeatedModel = try compiledFixture(CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift")
        let compilation = model.program
        let repeated = repeatedModel.program
        let rendered = try CheckedTurn(model: CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift").bundle
        let repeatedRendered = try CheckedTurn(model: CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineModels.swift").bundle
        #expect(rendered.tla.contains("increment =="))
        var machine = CompilerPipelineAlgorithmModel()
        let transitionBefore = machine
        try machine._step(.increment)

        #expect(repeated.identity == compilation.identity)
        #expect(rendered == repeatedRendered)
        #expect(transitionBefore.count == 0)
        #expect(machine.count == 1)
    }

    @Test("macro-generated consumers and rendering retain the compiled identity")
    func macroGeneratedConsumersUseCompiledPayload() throws {
        let model = try compiledFixture(CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift")
        let repeatedModel = try compiledFixture(CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift")
        let compilation = model.program
        let repeated = repeatedModel.program
        let rendered = try CheckedTurn(model: CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift").bundle
        let repeatedRendered = try CheckedTurn(model: CompilerPipelineGeneratedModel.self, in: "CompilerPipelineModels.swift").bundle
        #expect(rendered.tla.contains("increment =="))

        #expect(repeated.identity == compilation.identity)
        #expect(rendered == repeatedRendered)
    }

    @Test("lowering preserves each typed variable initialization form")
    func specMacroRetainsInitializationForms() throws {
        let program = try compiledFixture(CompilerPipelineInitializationModel.self, in: "CompilerPipelineModels.swift").program
        let repeated = try compiledFixture(CompilerPipelineInitializationModel.self, in: "CompilerPipelineModels.swift").program
        let seedID = try #require(program.layout.variables.first { $0.declaration.name == "seed" }?.id)
        let computedID = try #require(program.layout.variables.first { $0.declaration.name == "computed" }?.id)
        let choiceID = try #require(program.layout.variables.first { $0.declaration.name == "choice" }?.id)
        let initializations = program.behavior.initializations
        guard case .value(let seed)? = initializations.first(where: { $0.variable == seedID })?.initialization,
              case .value(let computed)? = initializations.first(where: { $0.variable == computedID })?.initialization,
              case .memberOf(let choice)? = initializations.first(where: { $0.variable == choiceID })?.initialization else {
            Issue.record("Expected the resolved literal, computed and membership initializers")
            return
        }
        #expect(seed.operation == .value(.integer(0)))
        #expect(seed.resultType == .int)
        #expect(computed.operation == .add)
        #expect(computed.resultType == .int)
        #expect(computed.children.map(\.operation) == [.stateVariable(seedID), .value(.integer(1))])
        #expect(choice.operation == .setLiteral)
        #expect(choice.resultType == .set(.int))
        #expect(choice.children.map(\.operation) == [.value(.integer(1)), .value(.integer(2))])
        #expect(repeated.identity == program.identity)
    }
}
