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

    @Test("call and return restore the caller environment after one atomic procedure step", arguments: [false, true])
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
        let (compilation, initial) = try initialState(of: spec, using: proof?.compilation)
        let afterCall = try apply("start", in: compilation, to: initial)
        #expect(try value(named: "pc", in: afterCall, compilation: compilation) == .string("enter"))
        #expect(try value(named: "workValue", in: afterCall, compilation: compilation) == .int(7))
        #expect(try value(named: "workOffset", in: afterCall, compilation: compilation) == .int(1))
        #expect(try value(named: "stack", in: afterCall, compilation: compilation) != .tuple([]))
        let output = try proof?.output ?? compilation.render()
        let rendered = output.tlaBundle.root.tla
        #expect(rendered.contains("pc' = \"enter\""))
        #expect(rendered.contains("pc' = \"procedure.work.enter\"") == false)
        #expect(rendered.contains("[procedure |-> \"work\", pc |->"))

        let afterReturn = try apply("procedure.work.enter", in: compilation, to: afterCall)
        #expect(try value(named: "output", in: afterReturn, compilation: compilation) == .int(8))
        #expect(try value(named: "workValue", in: afterReturn, compilation: compilation) == .int(0))
        #expect(try value(named: "workOffset", in: afterReturn, compilation: compilation) == .int(1))
        #expect(try value(named: "stack", in: afterReturn, compilation: compilation) == .tuple([]))
        #expect(try value(named: "pc", in: afterReturn, compilation: compilation)
            == .string(inWhile ? "start" : "finished"))
        if inWhile {
            let exited = try apply("start", in: compilation, to: afterReturn)
            #expect(try value(named: "pc", in: exited, compilation: compilation) == .string("finished"))
            #expect(try value(named: "output", in: exited, compilation: compilation) == .int(8))
#if compiler(>=6.2)
            let proof = try #require(proof)
            try recordCallWhileProof(output.tlaBundle.root, name: proof.name, bytes: proof.bytes)
            let source = URL(fileURLWithPath: #filePath)
            Attachment.record(Array(try Data(contentsOf: source)), named: source.lastPathComponent)
#endif
        }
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
        let spec = try loweredSpecification(model)
        let (compilation, initial) = try initialState(of: spec)
        let inOuter = try apply("start", in: compilation, to: initial)
        let inInner = try apply("procedure.outer.enter", in: compilation, to: inOuter)
        let outerPC = try value(named: "pc", in: inOuter, compilation: compilation)
        let innerPC = try value(named: "pc", in: inInner, compilation: compilation)
        #expect(outerPC != innerPC)
        let outerStack = try value(named: "stack", in: inOuter, compilation: compilation)
        let innerStack = try value(named: "stack", in: inInner, compilation: compilation)
        #expect(innerStack == outerStack)
        #expect(try value(named: "innerValue", in: inInner, compilation: compilation) == .int(4))

        let afterReturn = try apply("procedure.inner.enter", in: compilation, to: inInner)
        #expect(try value(named: "output", in: afterReturn, compilation: compilation) == .int(4))
        #expect(try value(named: "outerValue", in: afterReturn, compilation: compilation) == .int(0))
        #expect(try value(named: "innerValue", in: afterReturn, compilation: compilation) == .int(0))
        #expect(try value(named: "stack", in: afterReturn, compilation: compilation) == .tuple([]))
        #expect(try value(named: "pc", in: afterReturn, compilation: compilation) == .string("finished"))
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
        var machine = try ScopedControlProjectionMachine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))

        try machine.send(.start)
        let outer = try #require(machine.formalProjection(of: machine.snapshot).value(for: pc))
        try machine.send(.procedure_outer_enter)
        let inner = try #require(machine.formalProjection(of: machine.snapshot).value(for: pc))

        #expect(outer == .string(try formalName(ofProcedure: "outer")))
        #expect(inner == .string(try formalName(ofProcedure: "inner")))
    }

    @Test("Each processes keep recursive procedure frames and parameter slots independent", arguments: [false, true])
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
        let (compilation, initial) = try initialState(of: spec, using: proof?.compilation)
        let oneInOuter = try apply("start", process: .int(1), in: compilation, to: initial)
        let bothInOuter = try apply("start", process: .int(2), in: compilation, to: oneInOuter)
        #expect(try functionValue("outerValue", key: .int(1), in: bothInOuter, compilation: compilation) == .int(1))
        #expect(try functionValue("outerValue", key: .int(2), in: bothInOuter, compilation: compilation) == .int(2))

        let oneInInner = try apply("procedure.outer.enter", process: .int(1), in: compilation, to: bothInOuter)
        #expect(try functionValue("innerValue", key: .int(1), in: oneInInner, compilation: compilation) == .int(1))
        #expect(try functionValue("innerValue", key: .int(2), in: oneInInner, compilation: compilation) == .int(0))
        let stackBeforeNestedCall = try functionValue("stack", key: .int(1), in: bothInOuter, compilation: compilation)
        let stackDuringNestedCall = try functionValue("stack", key: .int(1), in: oneInInner, compilation: compilation)
        #expect(stackDuringNestedCall != stackBeforeNestedCall)

        let oneReturned = try apply("procedure.inner.enter", process: .int(1), in: compilation, to: oneInInner)
        #expect(try functionValue("seen", key: .int(1), in: oneReturned, compilation: compilation) == .int(1))
        #expect(try functionValue("seen", key: .int(2), in: oneReturned, compilation: compilation) == .int(0))
        #expect(try functionValue("innerValue", key: .int(1), in: oneReturned, compilation: compilation) == .int(0))
        #expect(try functionValue("outerValue", key: .int(1), in: oneReturned, compilation: compilation) == .int(1))
        #expect(try functionValue("outerValue", key: .int(2), in: oneReturned, compilation: compilation) == .int(2))
        #expect(try functionValue("pc", key: .int(1), in: oneReturned, compilation: compilation) == .string("resume"))

        let afterOuterReturn = try apply("procedure.outer.resume", process: .int(1), in: compilation, to: oneReturned)
        #expect(try functionValue("pc", key: .int(1), in: afterOuterReturn, compilation: compilation)
            == .string(inWhile ? "start" : "finished"))
        let oneFinished = inWhile
            ? try apply("start", process: .int(1), in: compilation, to: afterOuterReturn)
            : afterOuterReturn
        #expect(try functionValue("pc", key: .int(1), in: oneFinished, compilation: compilation) == .string("finished"))
        #expect(try functionValue("pc", key: .int(2), in: oneFinished, compilation: compilation)
            == functionValue("pc", key: .int(2), in: bothInOuter, compilation: compilation))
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

    private func initialState(
        of spec: TLASpec, using compiled: CompiledSpecification? = nil
    ) throws -> (CompiledSpecification, CompiledState) {
        let compilation = try compiled ?? spec.compile()
        let state = try #require(try CompiledRuntime(compilation: compilation).initialStates().first)
        return (compilation, state)
    }

    private func apply(_ label: String, in compilation: CompiledSpecification, to state: CompiledState) throws -> CompiledState {
        try #require(try successors(label, in: compilation, from: state).first)
    }

    private func apply(
        _ label: String,
        process: TLAValue,
        in compilation: CompiledSpecification,
        to state: CompiledState
    ) throws -> CompiledState {
        try #require(try successors(label, arguments: [process], in: compilation, from: state).first)
    }

    private func successors(
        _ label: String,
        arguments: [TLAValue]? = nil,
        in compilation: CompiledSpecification,
        from state: CompiledState
    ) throws -> [CompiledState] {
        let action = try #require(compilation.layout.testActionID(named: label))
        return try CompiledRuntime(compilation: compilation)
            .successors(for: action, from: state)
            .filter { successor in
                guard let arguments else { return true }
                return try successor.arguments.map { try $0.rendered(using: compilation.layout) } == arguments
            }
            .map(\.state)
    }

    private func value(named name: String, in state: CompiledState, compilation: CompiledSpecification) throws -> TLAValue {
        let variable = try #require(compilation.layout.testVariableID(named: name))
        return try state.value(for: variable).rendered(using: compilation.layout)
    }

    private func functionValue(
        _ root: String,
        key: TLAValue,
        in state: CompiledState,
        compilation: CompiledSpecification
    ) throws -> TLAValue {
        let formalValue = try value(named: root, in: state, compilation: compilation)
        guard case .function(let values) = formalValue else {
            throw ProcedureLoweringTestError.expectedFunction
        }
        return try #require(values[key])
    }
}

private enum ProcedureLoweringTestError: Error {
    case expectedFunction
}
