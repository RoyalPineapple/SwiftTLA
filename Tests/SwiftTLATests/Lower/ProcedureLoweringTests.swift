import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity
import SwiftTLAExport
import SwiftTLAMacros

@Suite("Procedure Lowering")
struct ProcedureLoweringTests {
    private func loweredSpecification(_ model: AlgorithmModel) -> TLASpec {
        let resolved = model.resolvingAtomicSteps()
        return AlgorithmLowerer.lower(
            resolved,
            processNames: resolved.exportedProcessNames(enclosingVariables: [])
        )
    }

    /// A module whose only content is the source algorithm `model`, as the process reader produces it.
    private func algorithmSpecification(_ model: AlgorithmModel) -> TLASpec {
        TLASpec(name: model.name, variables: [], actions: [], invariants: [], sourceAlgorithms: [Algorithm(model: model)])
    }

    @Test("compiled Algorithm identity alpha-normalizes local statement binders")
    func compiledAlgorithmIdentityAlphaNormalizesScopedBinders() throws {
        func model(letName: String, withName: String, chooseName: String) -> AlgorithmModel {
            AlgorithmModel(
                name: "ScopedFidelity",
                components: [
                    .shared(.init(root: "output", initialization: .value(.int(0)))),
                    .step(.init(label: .init(name: "start"), statements: [
                        .letBinding(variable: .local(letName), value: .int(1), [
                            .with(variable: withName, source: .setLiteral([.value(.int(1))]), [
                                .choose(variable: chooseName, domain: .setLiteral([.value(.int(1))]), [
                                    .set(target: .root("output"), value: .add(.variable(letName), .add(.variable(withName), .variable(chooseName))))
                                ])
                            ])
                        ])
                    ]))
                ]
            )
        }

        let parsed = try algorithmSpecification(model(letName: "first", withName: "second", chooseName: "third")).compile()
        let built = try algorithmSpecification(model(letName: "x", withName: "y", chooseName: "z")).compile()
        #expect(parsed.identity == built.identity)
    }

    @Test("Different assigned values have different compiled identities")
    func differentAlgorithmsHaveDifferentCompiledIdentities() throws {
        func compilation(assigning value: Int) throws -> LoweredModule {
            try algorithmSpecification(AlgorithmModel(
                name: "FidelityDifference",
                components: [
                    .shared(.init(root: "output", initialization: .value(.int(0)))),
                    .step(.init(label: .init(name: "start"), statements: [
                        .set(target: .root("output"), value: .int(value))
                    ]))
                ]
            )).compile()
        }
        #expect(try compilation(assigning: 1).identity != compilation(assigning: 2).identity)
    }

    @Test("a procedure call renders one atomic step with a frame for its caller", arguments: [false, true])
    func callReturnRestoresFrame(inWhile: Bool) throws {
        let model = AlgorithmModel(
            name: "ProcedureFrame",
            components: [
                .shared(.init(root: "output", initialization: .value(.int(0)))),
                .step(.init(label: .init(name: "start"), statements: [
                    .call(target: "work", arguments: [.int(7)])
                ], loopCondition: inWhile ? .equal(.variable("output"), .int(0)) : nil)),
                .step(.init(label: .init(name: "finished"), statements: [.stop])),
                .procedure(.init(
                    name: "work",
                    parameters: [.init(root: "workValue", initial: .int(0), swiftTypeName: "Int")],
                    components: [
                        .local(.init(root: "workOffset", initialization: .value(.int(1)), swiftTypeName: "Int")),
                        .step(.init(label: .init(name: "enter"), statements: [
                            .set(target: .root("output"), value: .add(.variable("workValue"), .variable("workOffset"))),
                            .return
                        ]))
                    ]
                ))
            ]
        )

        #expect(AlgorithmValidator.validate(model).isEmpty)
        _ = try algorithmSpecification(model).compile()
        let call = inWhile ? "while try await start() { try await work(7) }" : "try await start(); try await work(7)"
        let result = inWhile ? " -> Bool { output == 0 }" : " {}"
        let checked = try checkedModel(source: """
            @TLAModel struct ProcedureFrame {
                private(set) var output = 0
                @Process private static func run() async throws {
                    \(call)
                    try await finish()
                }
                private mutating func work(_ workValue: Int) async { await enter(workValue) }
                @Step private func start()\(result)
                @Step private mutating func enter(_ workValue: Int) {
                    let workOffset = 1
                    output = workValue + workOffset
                }
                @TLAName("finished") @Step private func finish() {}
            }
            """, declaration: "ProcedureFrame")
        let process = try #require(checked.processes.first)
        let plan = try #require(process.plan)
        let enter = try #require(process.positions.cases.firstIndex { $0.text == "enter" })
        let frames = try #require(plan.frames(at: enter))
        try #require(frames.count == 1)
        let frame = frames[0]
        let resume = try #require(frame.resume)
        let target = inWhile ? "start" : "finished"
        #expect(frame.procedure == "work")
        #expect(frame.arguments.map(\.kind) == [.int(7)])
        #expect(process.positions.cases[resume].text == target)
        let rendered = try checked.exported().tla
        #expect(rendered.contains(#"position' = "enter""#))
        #expect(!rendered.contains(#"position' = "procedure.work.enter""#))
        #expect(rendered.contains("LET workValue == 7 IN LET workOffset == 1 IN output' = workValue + workOffset /\\ position' = \"\(target)\""))
    }

    @Test("cross-procedure tail call keeps the original continuation and restores every frame slot")
    func crossProcedureTailCallUsesUnifiedFrame() throws {
        let model = AlgorithmModel(
            name: "TailProcedureFrame",
            components: [
                .shared(.init(root: "output", initialization: .value(.int(0)))),
                .step(.init(label: .init(name: "start"), statements: [
                    .call(target: "outer", arguments: [.int(4)])
                ])),
                .step(.init(label: .init(name: "finished"), statements: [.stop])),
                .procedure(.init(
                    name: "outer",
                    parameters: [.init(root: "outerValue", initial: .int(0), swiftTypeName: "Int")],
                    components: [.step(.init(label: .init(name: "enter"), statements: [
                        .call(target: "inner", arguments: [.variable("outerValue")]),
                        .return
                    ]))]
                )),
                .procedure(.init(
                    name: "inner",
                    parameters: [.init(root: "innerValue", initial: .int(0), swiftTypeName: "Int")],
                    components: [.step(.init(label: .init(name: "enter"), statements: [
                        .set(target: .root("output"), value: .variable("innerValue")),
                        .return
                    ]))]
                ))
            ]
        )

        #expect(AlgorithmValidator.validate(model).isEmpty)
        _ = loweredSpecification(model)
    }

    @Test("generated projection distinguishes the same label in different procedures")
    func generatedProjectionPreservesScopedControlLocations() throws {
        let compilation = try syntaxSpecification(ScopedControlProjectionMachine.self, in: "ScopedControlProjectionFixtures.swift")
        func formalName(ofProcedure name: String) throws -> String {
            let location = try #require(compilation.layout.controlLocations.first {
                guard case .procedure(_, let ownerName) = $0.owner else { return false }
                return ownerName == name && $0.sourceName == "enter"
            })
            return location.formalName
        }
        var machine = try ScopedControlProjectionMachine.Machine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))

        try machine.step(.start)
        let outer = try #require(machine.formalProjection(of: machine.snapshot).value(for: pc))
        try machine.step(.procedure_outer_enter)
        let nested = try machine.formalProjection(of: machine.snapshot)
        let inner = try #require(nested.value(for: pc))

        #expect(outer == .string(try formalName(ofProcedure: "outer")))
        #expect(inner == .string(try formalName(ofProcedure: "inner")))
        #expect(nested.value(for: stack) == .tuple([
            .record(["procedure": .string("inner"), "pc": .string("resume")]),
            .record(["procedure": .string("outer"), "pc": .string("finish")])
        ]))
        try machine.step(.procedure_inner_enter)
        #expect(try machine.enabledActions() == [.procedure_outer_resume])
        try machine.step(.procedure_outer_resume)
        #expect(try machine.enabledActions() == [.finish])
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: stack) == .tuple([]))
    }

    @Test("Each processes bind procedure actions to their process type", arguments: [false, true])
    func eachProcessesIsolateProcedureFrames(inWhile: Bool) throws {
        let workers: [TLAValue] = [.int(1), .int(2)]
        let model = AlgorithmModel(
            name: "ProcessProcedureFrame",
            components: [
                .shared(.init(root: "seen", initialization: .value(.function([
                    .int(1): .int(0),
                    .int(2): .int(0)
                ])), swiftTypeName: "Function<Worker, Int>")),
                .process(.init(
                    typeName: "Worker",
                    population: .family(.setLiteral(workers.map(StateExpr.value))),
                    fairness: .none,
                    components: [
                        .step(.init(label: .init(name: "start"), statements: [
                            .call(target: "outer", arguments: [.currentProcess])
                        ], loopCondition: inWhile ? .equal(.functionApply(.variable("seen"), .currentProcess), .int(0)) : nil)),
                        .step(.init(label: .init(name: "finished"), statements: [.stop]))
                    ]
                )),
                .procedure(.init(
                    name: "outer",
                    parameters: [.init(root: "outerValue", initial: .int(0), swiftTypeName: "Int")],
                    components: [.step(.init(label: .init(name: "enter"), statements: [
                        .call(target: "inner", arguments: [.variable("outerValue")])
                    ])), .step(.init(label: .init(name: "resume"), statements: [.return]))]
                )),
                .procedure(.init(
                    name: "inner",
                    parameters: [.init(root: "innerValue", initial: .int(0), swiftTypeName: "Int")],
                    components: [.step(.init(label: .init(name: "enter"), statements: [
                        .set(target: .function(base: .root("seen"), key: .variable("innerValue")), value: .variable("innerValue")),
                        .return
                    ]))]
                ))
            ]
        )

        #expect(AlgorithmValidator.validate(model).isEmpty)
        let spec = loweredSpecification(model)
        let procedureAction = try #require(spec.actions.first { $0.name == "procedure.outer.enter" })
        #expect(procedureAction.bindings.map(\.generatedSwiftType) == ["Worker"])
    }
}

private enum ProcedureLoweringTestError: Error {
    case expectedFunction
}
