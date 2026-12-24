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

    private func decode(_ coded: some _QueuedStateCoding, from reader: inout _QueuedStateReader) throws -> Machine? {
        try coded._decodingQueuedState(from: &reader) as? Machine
    }

    @Test("The generated machine writes its state compactly")
    func machineWritesItsState() {
        // The checker's edge finds the codec by a cast at run time, so the test asks the same way.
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

    @Test("Every reachable state comes back equal, read in order by a fresh table and in any order by the writer's")
    func everyStateRoundTrips() throws {
        let states = try reachable()
        #expect(states.count > 100)
        let strings = _QueuedStrings()
        var writer = _QueuedStateWriter(strings: strings)
        var offsets: [Int] = []
        for machine in states {
            offsets.append(writer.bytes.count)
            try machine._encodeQueuedState(into: &writer)
        }
        var inOrder = _QueuedStateReader(bytes: writer.bytes, position: 0, strings: _QueuedStrings())
        for machine in states {
            let decoded = try #require(try decode(machine, from: &inOrder))
            #expect(decoded.snapshot == machine.snapshot)
            #expect(decoded.hasSameConfiguration(as: machine))
        }
        #expect(inOrder.isAtEnd)
        for (number, offset) in zip(states.indices, offsets).reversed() {
            var reader = _QueuedStateReader(bytes: writer.bytes, position: offset, strings: strings)
            #expect(try decode(states[number], from: &reader)?.snapshot == states[number].snapshot)
        }
    }
}
