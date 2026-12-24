@testable import SwiftTLA
import Testing

struct QueuedStateCodingTests {
    private typealias Machine = QueuedStateCodingShelf.Machine

    /// Every reachable state, in breadth-first order.
    private func reachable() throws -> [Machine] {
        var seen: Set<Machine.Snapshot> = []
        var order: [Machine] = []
        var pending = try Machine.initialMachines()
        while let machine = pending.popLast() {
            guard seen.insert(machine.snapshot).inserted else { continue }
            order.append(machine)
            pending += try machine.successors().map { $0.machine }
        }
        return order
    }

    private func check(queueMemoryCeiling: Int?) throws -> MachineValidationSummary<Machine.Property> {
        var checks = ModelChecks<Machine.Property>(properties: [.bounded], checkDeadlock: false)
        checks.queueMemoryCeiling = queueMemoryCeiling
        return try MachineValidator.run(initialMachines: Machine.initialMachines(), maximumStates: 100_000,
                                        checking: checks, stopOnViolation: false) { _ in }
    }

    @Test("The generated machine writes its state compactly")
    func machineWritesItsState() {
        // The queue finds the codec by a cast at run time, so the test asks the same way.
        let type: Any.Type = Machine.self
        #expect(type is any _QueuedStateCoding.Type)
    }

    @Test("Optional values come back as they were written")
    func optionalsRoundTrip() throws {
        let values: [Int?] = [nil, 0, -7, nil, 1 << 40]
        var writer = _QueuedStateWriter(strings: _QueuedStrings())
        for value in values { try _queuedEncode(value, into: &writer) }
        var reader = _QueuedStateReader(bytes: writer.bytes, position: 0, strings: _QueuedStrings())
        for value in values {
            let decoded: Int? = try _queuedDecode(from: &reader)
            #expect(decoded == value)
        }
    }

    @Test("Every reachable state comes back from disk equal to the state that was queued, after the states kept in memory")
    func everyStateRoundTrips() throws {
        let states = try reachable()
        #expect(states.count > 100)
        // Enough rounds to fill several chunks, so states are read from files, after strings and finite tables
        // were first learned, and from the chunk still being written.
        let rounds = QueuedStates<Machine>.chunkBytes / 8 / states.count * 3 + 2
        var queue = QueuedStates<Machine>(memoryCeiling: 0)
        for machine in states { try queue.append(machine, toDisk: false) }
        for _ in 0..<rounds { for machine in states { try queue.append(machine, toDisk: true) } }
        #expect(queue.spilledStates == rounds * states.count)
        #expect(queue.peakDiskBytes > QueuedStates<Machine>.chunkBytes)
        #expect(throws: _QueuedStateDecodingError.self) { _ = try queue.removeFirst(fromDisk: true) }
        for machine in states { #expect(try queue.removeFirst(fromDisk: false).snapshot == machine.snapshot) }
        for _ in 0..<rounds {
            for machine in states {
                let decoded = try queue.removeFirst(fromDisk: true)
                #expect(decoded.snapshot == machine.snapshot)
                #expect(decoded.hasSameConfiguration(as: machine))
            }
        }
        #expect(queue.count == 0)
        queue.removeSpillDirectory()
    }

    @Test("A queue under its memory ceiling keeps every state as a Swift value")
    func underTheCeilingNothingSpills() throws {
        let summary = try check(queueMemoryCeiling: nil)
        #expect(summary.spilledStates == 0)
        #expect(summary.states == (try reachable()).count)
    }

    @Test("A check forced past its memory ceiling spills and finds the same states, edges and results")
    func forcedSpillKeepsTheResult() throws {
        let inMemory = try check(queueMemoryCeiling: nil)
        let spilled = try check(queueMemoryCeiling: 0)
        #expect(spilled.spilledStates > 0)
        #expect(spilled.spilledStates < spilled.states)
        #expect(spilled.completion == .exhausted)
        #expect(spilled.states == inMemory.states)
        #expect(spilled.edges == inMemory.edges)
        #expect(spilled.maximumLevel == inMemory.maximumLevel)
        #expect(spilled.violatedInvariants == inMemory.violatedInvariants)
    }
}
