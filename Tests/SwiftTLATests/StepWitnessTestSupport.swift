import Testing
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// What plain Swift says one action does to one state.
enum ExpectedStep<Plain: Equatable> {
    case next(Plain)
    case disabled
    case failure(NativeMachineEvaluationError)
}

/// Walks a generated machine and requires `send` and `successors(for:)` to agree with a
/// hand-written transition function at every visited state, for every action.
struct StepWitness<Machine: GeneratedModelMachine, Plain: Equatable> {
    let actions: [Machine.Action]
    /// Must build new collections, so a write through a shared buffer cannot change the copy too.
    let plain: (Machine.State) -> Plain
    let expected: (Plain, Machine.Action) -> ExpectedStep<Plain>
    let successors: (Machine, Machine.Action) throws -> [Machine]
    let send: (inout Machine, Machine.Action) throws -> Void

    func check(from initial: [Machine], steps: Int) throws {
        #expect(initial.count > 1)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        var visited = 0
        for start in initial {
            var walker = start
            for _ in 0..<steps {
                let before = plain(walker.state)
                var enabled: [(action: Machine.Action, after: Plain)] = []
                for action in actions {
                    let outcome = expected(before, action)
                    try compare(walker, action, outcome)
                    if case .next(let after) = outcome { enabled.append((action, after)) }
                }
                // Every other holder is gone here, so this `send` owns the collection buffers.
                #expect(plain(walker.state) == before)
                visited += 1
                guard !enabled.isEmpty else { break }
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let choice = enabled[Int((seed >> 33) % UInt64(enabled.count))]
                try send(&walker, choice.action)
                #expect(plain(walker.state) == choice.after)
            }
        }
        #expect(visited > initial.count)
    }

    private func compare(_ machine: Machine, _ action: Machine.Action, _ outcome: ExpectedStep<Plain>) throws {
        let prior = machine.snapshot
        var sent = machine
        switch outcome {
        case .next(let after):
            let reported = try successors(machine, action)
            #expect(reported.count == 1)
            #expect(reported.first.map { plain($0.state) } == after)
            try send(&sent, action)
            #expect(plain(sent.state) == after)
            #expect(reported.first?.snapshot == sent.snapshot)
        case .disabled:
            #expect(try successors(machine, action).isEmpty)
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try send(&sent, action) }
            #expect(sent.snapshot == prior)
        case .failure(let reason):
            #expect(throws: reason) { _ = try successors(machine, action) }
            #expect(throws: reason) { try send(&sent, action) }
            #expect(sent.snapshot == prior)
        }
        // The copy that was sent must not have written through to the machine it was copied from.
        #expect(machine.snapshot == prior)
    }
}

/// Checked addition, as the generated machine reports it.
func checkedSum(_ left: Int, _ right: Int) -> Result<Int, NativeMachineEvaluationError> {
    let result = left.addingReportingOverflow(right)
    return result.overflow ? .failure(.integerOverflow(.addition, operands: [left, right])) : .success(result.partialValue)
}

/// The generated commit of each action whose collection writes change the collection in place, by action name.
func inPlaceCommits<Model>(_ model: Model.Type, in fixtures: String) throws -> [String: String] {
    let compilation = try syntaxSpecification(model, in: fixtures)
    let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
    var emitter = NativeSwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: String(describing: model))))
    var functions: [String: String] = [:]
    for member in try emitter.machineMembers() {
        if let function = member.as(FunctionDeclSyntax.self) { functions[function.name.text] = function.description }
    }
    var commits: [String: String] = [:]
    for action in program.behavior.actions {
        guard case .inPlace = emitter.stepPath(for: action) else { continue }
        if let commit = functions["_commit\(action.id.ordinal)"] {
            commits[program.layout.actions[action.id.ordinal].declaration.name] = commit
        }
    }
    return commits
}
