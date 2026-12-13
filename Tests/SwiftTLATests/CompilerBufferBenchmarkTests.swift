import Foundation
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

private enum BufferOwnership: String {
    case unique, aliased
}

private func bufferModel(width: Int) -> String {
    let entries = Array(repeating: "0", count: width).joined(separator: ", ")
    return """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum BufferMachine {
            struct State {
                var left: [Int]
                var right: [Int]
                var ready: Bool = true
                var limit: Int = 9223372036854775807
            }
            enum Action: String, CaseIterable, Sendable { case write, refuse, overflow }
            static let spec: TLASpec = #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
                let state = State.initially(in: scope, left: .value([\(entries)]), right: .value([\(entries)]))
                Do(Action.write) {
                    Guard(state.ready == true)
                    state.left[1].set(state.left[1] + 1)
                    state.right[2].set(state.right[2] + 1)
                }
                Do(Action.refuse) {
                    Guard(state.ready == false)
                    state.left[1].set(state.limit + 1)
                    state.right[2].set(1)
                }
                Do(Action.overflow) {
                    state.left[1].set(state.left[1] + 1)
                    state.right[2].set(state.limit + 1)
                }
            }
        }
        """
}

private func bufferClient(ownership: BufferOwnership, width: Int) -> String {
    #"""
    import SwiftTLA

    @main struct Client {
        static func main() throws {
            try checkOutcomes()
            try measure(aliased: \#(ownership == .aliased), seed: benchmarkSeed())
        }

        static func checkOutcomes() throws {
            var machine = try BufferMachine.Machine.makeMachine()
            let entry = machine.snapshot
            let disabled = try machine.isEnabled(.refuse)
            precondition(!disabled)
            do {
                try machine.send(.refuse)
                preconditionFailure("disabled write must refuse without evaluating its overflow")
            } catch GeneratedMachineError.noMatchingSuccessor {}
            precondition(machine.snapshot == entry)
            do {
                try machine.send(.overflow)
                preconditionFailure("first overflow must refuse both writes")
            } catch let error as NativeMachineEvaluationError {
                precondition(error == .integerOverflow(.addition, operands: [Int.max, 1]))
            }
            precondition(machine.snapshot == entry)
            let visited = try machine.successors(for: .write)
            try machine.send(.write)
            precondition(visited.count == 1 && visited[0].snapshot == machine.snapshot)
            check(machine.state, expected: 1)
        }

        static func measure(aliased: Bool, seed: Int) throws {
            var machine = try BufferMachine.Machine.makeMachine()
            let warmupWrites = 1 + seed % 4
            for _ in 0..<warmupWrites { try machine.send(.write) }
            let sends = 4096
            var leftChanges = 0
            var rightChanges = 0
            var elapsed: Duration = .zero
            for step in 1...sends {
                let beforeLeft = address(machine.state.left)
                let beforeRight = address(machine.state.right)
                let old = aliased ? machine.state : nil
                let start = ContinuousClock.now
                try sendBufferAction(.write, through: &machine)
                elapsed += ContinuousClock.now - start
                if let old {
                    let expected = warmupWrites + step - 1
                    precondition(old.left[0] == expected && old.right[1] == expected)
                    precondition(address(old.left) == beforeLeft && address(old.right) == beforeRight)
                }
                if address(machine.state.left) != beforeLeft { leftChanges += 1 }
                if address(machine.state.right) != beforeRight { rightChanges += 1 }
            }
            check(machine.state, expected: sends + warmupWrites)
            if aliased {
                precondition(leftChanges == sends && rightChanges == sends)
            }
            print("compiler-buffer-runtime width=\#(width) aliased=\(aliased) sends=\(sends)"
                + " leftAddressChanges=\(leftChanges) rightAddressChanges=\(rightChanges) sendWall=\(elapsed)"
                + " inputSeed=\(seed) warmupWrites=\(warmupWrites)"
                + " leftValue=\(machine.state.left[0]) rightValue=\(machine.state.right[1])")
        }

        static func check(_ state: BufferMachine.State, expected: Int) {
            precondition(state.left.count == \#(width) && state.right.count == \#(width))
            precondition(state.left[0] == expected && state.right[1] == expected)
            precondition(state.left.dropFirst().allSatisfy { $0 == 0 })
            precondition(state.right[0] == 0 && state.right.dropFirst(2).allSatisfy { $0 == 0 })
            precondition(state.ready && state.limit == Int.max)
        }

        static func address(_ values: [Int]) -> UInt {
            values.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress!) }
        }
    }
    """#
}

private let bufferWorkload = #"""
import SwiftTLA

@inline(never)
func sendBufferAction(_ action: BufferMachine.Action, through machine: inout BufferMachine.Machine) throws {
    try machine.send(action)
}
"""#

struct CompilerBufferBenchmarkTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTTLA_BUFFER_BENCHMARK_MODE"] != nil))
    func sample() async throws {
        let env = ProcessInfo.processInfo.environment
        try #require(env["SWIFTTLA_VALIDATION_SCRATCH_PATH"] != nil, "Run this benchmark through scripts/local-validation.sh")
        let mode = try #require(env["SWIFTTLA_BUFFER_BENCHMARK_MODE"].flatMap(BufferOwnership.init(rawValue:)),
            "Choose unique or aliased")
        let width = try #require(env["SWIFTTLA_BUFFER_BENCHMARK_WIDTH"].flatMap(Int.init))
        try #require([16, 128, 512].contains(width), "Choose width 16, 128 or 512")
        print("compiler-buffer-start mode=\(mode.rawValue) width=\(width)")
        let destination = try env["SWIFTTLA_BUFFER_BENCHMARK_ARTIFACTS"].map { path in
            try #require(path.hasPrefix("/"), "Supply an absolute artifacts directory")
            var isDirectory: ObjCBool = false
            try #require(FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue)
            return URL(fileURLWithPath: path)
        }
        let name = "buffer-\(mode.rawValue)-\(width)"
        let benchmark = ExternalConsumerBenchmark(optimized: true,
            executableOutput: destination?.appendingPathComponent(name),
            silOutput: destination?.appendingPathComponent(name + ".sil"))
        let source = bufferModel(width: width)
        let selected = await onGeneratorStack {
            Result {
                let model = try CompiledModel(source: source, declarationNamed: "BufferMachine")
                let path = model.executionReport.actions.first { $0.name == "write" }?.path
                let action = model.program.layout.actions.first { $0.declaration.name == "write" }
                let machine = try model.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }
                    .first { $0.name.text == "Machine" }
                let step = machine?.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
                    .first { function in action.map { function.name.text == "_step\($0.id.ordinal)" } == true }
                return (path, step?.body?.description)
            }
        }
        let (reportedPath, step) = try selected.get()
        try #require(reportedPath == .inPlace, "Expected both collection writes on the in-place path; found \(reportedPath as Any)")
        let body = try #require(step)
        try #require(body.contains("[_key0 - 1] = _element0") && body.contains("[_key1 - 1] = _element1"),
            "The tested step must commit two element stores to its buffers")
        let files = [
            ("BufferMachine.swift", source),
            ("Client.swift", bufferClient(ownership: mode, width: width)),
            ("Workload.swift", bufferWorkload), ("Input.swift", externalBenchmarkInput)
        ]
        let result = try runExternalGeneratedConsumer(files: files, benchmark: benchmark, recordBuild: { build in
            print("compiler-buffer-build mode=\(mode.rawValue) width=\(width) compileLinkWall=\(build.wallTime)"
                + " executableBytes=\(build.executableBytes) peakRSSBytes=\(build.maximumResidentBytes.map(String.init) ?? "unavailable")")
        })
        try #require(result.status == 0, Comment(rawValue: result.output))
        print(result.output, terminator: "")
    }
}
