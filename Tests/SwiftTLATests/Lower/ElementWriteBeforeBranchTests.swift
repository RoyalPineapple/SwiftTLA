import Testing
import SwiftTLA

/// The state of `ElementWriteBeforeBranch` computed in plain Swift, one value at a time.
private struct PlainTally: Equatable {
    var counts: [Int]
    var cursor = 0
    var firsts = 0
    var repeats = 0
    var last = 0

    init(width: Int) { counts = Array(repeating: 0, count: width) }

    init(_ state: ElementWriteBeforeBranch.State) {
        counts = state.counts
        cursor = state.cursor
        firsts = state.firsts
        repeats = state.repeats
        last = state.last
    }

    /// The next state, or nil when the guard disables the step. The inputs never divide by zero.
    func tally(_ value: Int, limit: Int) -> Self? {
        var next = self
        next.cursor += 1
        next.counts[value - 1] += 1
        let count = next.counts[value - 1]
        guard count <= limit else { return nil }
        if count == 1 {
            next.firsts += 1
        } else {
            next.repeats += 1
            next.last = 12 / (3 - count)
        }
        return next
    }
}

/// The address of an array's buffer. The array is not kept, so the caller's copy stays the only holder.
private func bufferAddress(_ array: [Int]) -> UInt {
    array.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) }
}

@Suite("An element write before the branches of a step")
struct ElementWriteBeforeBranchTests {
    /// Each input reaches the end, or stops at a step the guard disables. A division by zero would trap in the
    /// authored step, so no input reaches a count of three under a limit of three or more.
    private static let inputs: [(width: Int, input: [Int], limit: Int)] = [
        (0, [], 9), (1, [1], 9), (3, [2, 2, 1, 2, 3, 3], 2), (4, [4, 1, 4, 2, 1, 3], 9),
        (2, [1, 2, 1, 1], 2), (2, [2, 1, 2, 1], 9),
    ]

    @Test("each step, through successors, send and the run, equals plain Swift; the guard and the branches read the written element",
          arguments: inputs.indices)
    func stepsLikePlainSwift(_ index: Int) throws {
        let (width, input, limit) = Self.inputs[index]
        typealias Machine = ElementWriteBeforeBranch.Machine
        let start = try Machine.makeMachine(configuration: .init(width: width, input: input, limit: limit))

        var stepped = start
        var plain = PlainTally(width: width)
        #expect(PlainTally(stepped.state) == plain)
        var finished = true
        for value in input {
            let before = stepped.snapshot
            switch plain.tally(value, limit: limit) {
            case let next?:
                #expect(try stepped.successors(for: .tally).map { PlainTally($0.state) } == [next])
                try stepped.step(.tally)
                plain = next
            case nil:
                #expect(try stepped.successors(for: .tally).isEmpty)
                #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "counts[input[cursor] - 1] + 1 <= limit does not hold")) { try stepped.step(.tally) }
                finished = false
            }
            #expect(PlainTally(stepped.state) == plain)
            if !finished {
                // A disabled step leaves every variable, the written array included, as it was.
                #expect(stepped.snapshot == before)
                break
            }
        }

        var run = start
        if finished {
            _ = try run.runToCompletion(maximumSteps: input.count + 3)
        } else {
            #expect(throws: RunToCompletionError.deadlock(location: "tally")) { _ = try run.runToCompletion(maximumSteps: input.count + 3) }
        }
        #expect(PlainTally(run.state) == plain)
    }

    @Test("A disabled step leaves the element and a Swift copy that shares its buffer as they were")
    func keepsAliasedBufferOnRefusal() throws {
        var machine = try ElementWriteBeforeBranch.Machine.makeMachine(configuration: .init(width: 2, input: [1, 1, 1], limit: 2))
        try machine.step(.tally)
        try machine.step(.tally)
        let alias = machine.state.counts
        let before = machine.snapshot
        #expect(alias == [2, 0])
        #expect(bufferAddress(machine.state.counts) == bufferAddress(alias))
        // The third step would write 3, so its guard at limit 2 says no before it writes.
        #expect(try machine.successors(for: .tally).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "counts[input[cursor] - 1] + 1 <= limit does not hold")) { try machine.step(.tally) }
        #expect(machine.snapshot == before)
        #expect(machine.state.counts == [2, 0])
        #expect(alias == [2, 0])
        withExtendedLifetime(alias) {}
    }

    #if os(macOS) || os(Linux)
    @Test("A repeat that reaches a count of three under a limit of three divides by zero and stops the process")
    func divisionByZeroStopsTheProcess() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            guard var machine = try? ElementWriteBeforeBranch.Machine.makeMachine(
                configuration: .init(width: 2, input: [1, 1, 1], limit: 3)) else { return }
            guard (try? machine.step(.tally)) != nil, (try? machine.step(.tally)) != nil else { return }
            // The third step writes 3, passes the guard at limit 3, and computes 12 / (3 - 3).
            _ = try? machine.step(.tally)
        }
    }
    #endif
}
