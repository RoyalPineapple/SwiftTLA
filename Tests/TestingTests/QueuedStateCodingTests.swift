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
            pending += try machine.successors().map(\.machine)
        }
        return order
    }

    @Test("The generated machine writes its state compactly")
    func machineWritesItsState() {
        #expect(Machine.self is any _QueuedStateCoding.Type)
    }

    @Test("Every reachable state comes back from the compact queue equal to the state that was queued")
    func everyStateRoundTrips() throws {
        let states = try reachable()
        #expect(states.count > 100)
        // Twice through the queue, so states are read after strings and finite tables were first learned.
        var queue = QueuedStates<Machine>(memoryCeiling: 1 << 30, verifies: true)
        for machine in states + states { queue.append(machine) }
        #expect(queue.encodedStates == states.count * 2)
        for machine in states + states {
            let decoded = try queue.removeFirst()
            #expect(decoded.snapshot == machine.snapshot)
            #expect(decoded.hasSameConfiguration(as: machine))
        }
        #expect(queue.count == 0)
    }

    @Test("A queue past its memory ceiling spills chunks to disk and reads them back in order")
    func spilledChunksComeBackInOrder() throws {
        let states = try reachable()
        var queue = QueuedStates<Machine>(memoryCeiling: 0, verifies: true)
        let rounds = QueuedStates<Machine>.chunkBytes / 8 / states.count + 2
        for _ in 0..<rounds { for machine in states { queue.append(machine) } }
        var taken = 0
        for _ in 0..<rounds {
            for machine in states {
                #expect(try queue.removeFirst().snapshot == machine.snapshot)
                taken += 1
            }
        }
        #expect(taken == rounds * states.count)
        #expect(queue.peakDiskBytes > 0)
        queue.removeSpillDirectory()
    }
}
