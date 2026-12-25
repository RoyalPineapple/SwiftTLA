@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

/// A copy removed and opened again under the same id in one step starts fresh, as the export starts it.
/// `CopyReplacementTLCTests` holds the export to the same goals.
struct CopyReplacementTests {
    private typealias Machine = TicketHall.Machine

    private func client(_ machine: Machine) throws -> TicketClient.Machine {
        let copy = try #require(machine.snapshot.members.flatMap(\.copies).first)
        return try #require(copy.machine as? TicketClient.Machine)
    }

    private func requests(_ machine: Machine) -> Int {
        machine.snapshot.queues.joined().filter { $0.address?.operation == "issue" && $0.baseName != "_return_issue" }.count
    }

    /// Takes inside steps until `done` holds, at most `limit` of them.
    private func run(_ machine: inout Machine, limit: Int = 8, until done: (Machine) throws -> Bool) throws {
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        for _ in 0..<limit where try !done(machine) {
            let next = try (1...machine.layout.count).flatMap { try machine.insideStep($0, checking: &context) }
            machine = try #require(next.first).machine
        }
        try #require(try done(machine))
    }

    @Test("A linked copy reopened in one step starts fresh", arguments: [false, true])
    func reopenedCopyStartsFresh(afterServing: Bool) throws {
        let id = MemberID<TicketClient>(number: 1)
        var machine = try #require(try Machine.initialMachines(copies: ["clients": 1]).first)
        try machine.step(.open(id: id))
        let fresh = try client(machine).snapshot
        if afterServing {
            try run(&machine) { try $0._systemModel().served }
        } else {
            try run(&machine) { self.requests($0) == 1 }
        }
        #expect(try client(machine).snapshot != fresh)
        try machine.step(.reopen(id: id))
        #expect(try client(machine).snapshot == fresh)
    }

    @Test("A copy reopened inside an outer model starts fresh too")
    func nestedReopenedCopyStartsFresh() throws {
        typealias Outer = NestedTicketStore.Machine
        var frontier = try Outer.initialMachines(copies: ["hall.clients": 1])
        var seen = Set(frontier.map(\.snapshot))
        var early = false, late = false
        while let machine = frontier.popLast() {
            let hall = try machine._systemModel().hall
            early = early || (hall.reopenedEarly && hall.servedAgain)
            late = late || (hall.reopenedLate && hall.servedAgain)
            var context = CheckingContext(registers: Outer.CheckingRegisters())
            for step in try machine.steps(checking: &context) where seen.insert(step.machine.snapshot).inserted {
                frontier.append(step.machine)
            }
        }
        #expect(early)
        #expect(late)
    }

    @Test("The reopened client is served again, as in the export")
    func reopenedCopyIsServedAgain() async throws {
        let report = try await #check(TicketHall.self, copies: [\.$clients: 1])
        #expect(report.claims["freshAfterEarlyReopen"] == .reached)
        #expect(report.claims["freshAfterLateReopen"] == .reached)
    }

    @Test("Fairness on a field next to an owned member with a process asks for a step that changes that field")
    func projectedFairnessNextToAProcess() async throws {
        let report = try await #check(ProjectedTicker.self)
        #expect(report.outcome == .held)
    }
}
