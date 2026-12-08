import Foundation
@testable import SwiftTLA
import Testing
import UpstreamParity
import SwiftTLAMacros

@Suite("Procedure Lowering")
struct ProcedureLoweringTests {
    private func loweredSpecification(_ model: AlgorithmModel) throws -> TLASpec {
        let resolved = model.resolvingAtomicSteps()
        return try AlgorithmLowerer.lower(
            resolved,
            processNames: AuthoredPlusCalAlgorithmPlan(resolved).processNames
        )
    }

    @Test("compiled Algorithm identity alpha-normalizes local statement binders")
    func compiledAlgorithmIdentityAlphaNormalizesScopedBinders() throws {
        func model(letName: String, withName: String, chooseName: String) -> AlgorithmModel {
            AlgorithmModel(
                name: "ScopedFidelity",
                components: [
                    .shared(.init(root: "output", initialization: .value(.int(0)))),
                    .step(.init(label: .init(name: "start"), statements: [
                        .letBinding(variable: letName, value: .int(1), [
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

        let parsed = try TLASpec("ScopedFidelity") {
            Algorithm(model: model(letName: "first", withName: "second", chooseName: "third"))
        }.compile()
        let built = try TLASpec("ScopedFidelity") {
            Algorithm(model: model(letName: "x", withName: "y", chooseName: "z"))
        }.compile()
        #expect(parsed.identity == built.identity)
    }

    @Test("Different assigned values have different compiled identities")
    func differentAlgorithmsHaveDifferentCompiledIdentities() throws {
        func compilation(assigning value: Int) throws -> CompiledSpecification {
            try TLASpec("FidelityDifference") {
                Algorithm(model: AlgorithmModel(
                    name: "FidelityDifference",
                    components: [
                        .shared(.init(root: "output", initialization: .value(.int(0)))),
                        .step(.init(label: .init(name: "start"), statements: [
                            .set(target: .root("output"), value: .int(value))
                        ]))
                    ]
                ))
            }.compile()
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
        let spec = TLASpec(model.name) { Algorithm(model: model) }
        let proof = inWhile ? try SequentialControlOutputEvidence.callWhileProof(specification: spec) : nil
        try #require(!inWhile || proof != nil)
        let compilation = try proof?.compilation ?? spec.compile()
        let output = try proof?.output ?? compilation.render()
        let rendered = output.tlaBundle.root.tla
        #expect(rendered.contains("pc' = \"enter\""))
        #expect(rendered.contains("pc' = \"procedure.work.enter\"") == false)
        #expect(rendered.contains("[procedure |-> \"work\", pc |->"))
#if compiler(>=6.2)
        if let proof {
            try recordCallWhileProof(output.tlaBundle.root, name: proof.name, bytes: proof.bytes)
            let source = URL(fileURLWithPath: #filePath)
            Attachment.record(Array(try Data(contentsOf: source)), named: source.lastPathComponent)
        }
#endif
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
        _ = try loweredSpecification(model)
    }

    @Test("generated projection distinguishes the same label in different procedures")
    func generatedProjectionPreservesScopedControlLocations() throws {
        let compilation = try ScopedControlProjectionMachine.spec.compile()
        func formalName(ofProcedure name: String) throws -> String {
            let location = try #require(compilation.layout.controlLocations.first {
                guard case .procedure(_, let ownerName) = $0.owner else { return false }
                return ownerName == name && $0.sourceName == "enter"
            })
            return location.formalName
        }
        var machine = try ScopedControlProjectionMachine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))

        try machine.send(.start)
        let outer = try #require(machine.formalProjection(of: machine.snapshot).value(for: pc))
        try machine.send(.procedure_outer_enter)
        let inner = try #require(machine.formalProjection(of: machine.snapshot).value(for: pc))

        #expect(outer == .string(try formalName(ofProcedure: "outer")))
        #expect(inner == .string(try formalName(ofProcedure: "inner")))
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
        let spec = try loweredSpecification(model)
        let proof = inWhile
            ? try SequentialControlOutputEvidence.callWhileProof(
                specification: TLASpec(model.name) { Algorithm(model: model) }
            )
            : nil
        try #require(!inWhile || proof != nil)
        let procedureAction = try #require(spec.actions.first { $0.name == "procedure.outer.enter" })
        #expect(procedureAction.bindings.map(\.generatedSwiftType) == ["Worker"])
#if compiler(>=6.2)
        if let proof {
            try recordCallWhileProof(proof.output.tlaBundle.root, name: proof.name, bytes: proof.bytes)
        }
#endif
    }

#if compiler(>=6.2)
    private func recordCallWhileProof(_ module: TLAModuleFile, name: String, bytes: Data) throws {
        let cfg = try #require(module.cfg)
        Attachment.record(Array(module.tla.utf8), named: "\(module.name).tla")
        Attachment.record(Array(cfg.utf8), named: "\(module.name).cfg")
        Attachment.record(Array(bytes), named: "\(name).tla")
    }
#endif
}

private enum ProcedureLoweringTestError: Error {
    case expectedFunction
}
