@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

/// A copy removed and opened again under the same id in one step starts fresh, as the export starts it.
/// `CopyReplacementTLCTests` holds the export to the same goals.
struct CopyReplacementTests {
    private typealias Machine = _CheckedSubject<TicketHall>

    private func client(_ machine: Machine) throws -> _CheckedSubject<TicketClient> {
        let copy = try #require(machine.snapshot.members.flatMap(\.copies).first)
        return try #require(copy.machine as? _CheckedSubject<TicketClient>)
    }

    private func requests(_ machine: Machine) -> Int {
        machine.snapshot.queues.flatMap(\.pending).filter { $0.address?.operation == "issue" && $0.baseName != "_return_issue" }.count
    }

    /// Takes inside steps until `done` holds, at most `limit` of them.
    private func run(_ machine: inout Machine, limit: Int = 8, until done: (Machine) throws -> Bool) throws {
        for _ in 0..<limit where try !done(machine) {
            let next = try (1...machine.layout.count).flatMap { try machine.insideStep($0) }
            machine = try #require(next.first).successor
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
        typealias Outer = _CheckedSubject<NestedTicketStore>
        var frontier = try Outer.initialMachines(copies: ["hall.clients": 1])
        var seen = Set(frontier.map(\.snapshot))
        var early = false, late = false
        while let machine = frontier.popLast() {
            let hall = try machine._systemModel().hall
            early = early || (hall.reopenedEarly && hall.servedAgain)
            late = late || (hall.reopenedLate && hall.servedAgain)
            for step in try machine.steps() where seen.insert(step.successor.snapshot).inserted {
                frontier.append(step.successor)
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

    @Test("The holder's fair tick ignores the child's turn and a tick that only changes noise")
    func ownedFairnessProjection() throws {
        let start = try #require(try _CheckedSubject<ProjectedTicker>.initialMachines().first)
        let conditions = try start.fairnessConditions().filter { $0.matches(.tick) }
        try #require(conditions.count == 1)
        let tick = conditions[0]
        #expect(tick.name.hasPrefix("self."))
        #expect(!tick.isStrong)
        let changes = try #require(tick.changes)
        let visit = try #require(try start.successors().first { $0.action != .tick })
        #expect(try visit.machine._systemModel().visit.visits == 1)
        #expect(!tick.matches(visit.action))
        #expect(try !changes(start.snapshot, visit.machine.snapshot))

        let quiet = visit.machine
        var counted = 0
        var noise = 0
        try quiet.visitLive(.tick, inputOnly: true) { step in
            let model = try step.successor._systemModel()
            let changed = try changes(quiet.snapshot, step.successor.snapshot)
            if model.count == 1 {
                counted += 1
                #expect(changed)
            } else {
                noise += 1
                #expect(model.noise)
                #expect(!changed)
            }
            return true
        }
        #expect(counted == 1 && noise == 1)
    }

    @Test("Fairness on a field next to an owned member with a process asks for a step that changes that field")
    func projectedFairnessNextToAProcess() async throws {
        let report = try await #check(ProjectedTicker.self)
        #expect(report.outcome == .held)
    }
}
