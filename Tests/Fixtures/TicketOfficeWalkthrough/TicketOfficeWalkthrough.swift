import Foundation
import SwiftTLA
import SwiftTLANativeCompiler

@main
struct TicketOfficeWalkthrough {
    struct WalkthroughFailure: Error, CustomStringConvertible {
        let description: String
    }

    static func main() async throws {
        let withoutReservation = TicketOffice.Configuration(reserveFirst: false)
        let withReservation = TicketOffice.Configuration(reserveFirst: true)
        let start = try TicketOffice.Machine.makeMachine(configuration: withoutReservation)
        let broken = try check(start)
        print(broken)
        guard case .counterexample(let witness) = broken.outcome,
              broken.propertyResults[.oneSeat]?.observed == .violated,
              let location = witness.invariantLocation(for: .oneSeat) else {
            throw WalkthroughFailure(description: "Expected the double booking at the authored oneSeat invariant.")
        }
        print("Open the oneSeat declaration at \(location).")

        let replay = try witness.replay(from: start)
        guard replay.dispatch == .publicSend, replay.machine.state.booked == [1, 2] else {
            throw WalkthroughFailure(description: "Expected public replay to book the seat twice.")
        }

        let office = try TicketOffice.PurchaseSession(configuration: withoutReservation)
        let actions = witness.transitions.compactMap(\.action)
        for action in actions {
            try await office.send(action)
        }
        let doubleBooked = await office.state
        guard doubleBooked.booked == [1, 2], doubleBooked.pending.isEmpty else {
            throw WalkthroughFailure(description: "Expected the live office to replay both bookings.")
        }
        print("Live actor replay booked buyers \(doubleBooked.booked.sorted()).")

        let paymentRace = try TicketOffice.PurchaseSession(configuration: withoutReservation)
        try await paymentRace.purchase(for: 1) {
            try await paymentRace.purchase(for: 2) { true }
            return true
        }
        let raced = await paymentRace.state
        guard raced.booked == [1, 2] else {
            throw WalkthroughFailure(description: "Expected both purchases to finish across the payment suspension.")
        }
        print("Bob finished while Alice awaited approval. Both purchases succeeded.")

        let repaired = try check(TicketOffice.Machine.makeMachine(configuration: withReservation))
        print(repaired)
        guard case .exhausted(let graph) = repaired.outcome,
              repaired.propertyResults[.oneSeat]?.observed == .satisfied else {
            throw WalkthroughFailure(description: "Expected oneSeat to hold after an exhausted search.")
        }
        let transitions = graph.transitions
        let edgeCount = transitions.values.reduce(0) { $0 + $1.count }
        guard transitions.count == 5, edgeCount == 6 else {
            throw WalkthroughFailure(description: "Expected five reachable snapshots and six transitions.")
        }

        let protectedOffice = try TicketOffice.PurchaseSession(configuration: withReservation)
        guard actions.count == 4,
              case .begin(let firstBuyer) = actions[0],
              case .begin(let otherBuyer) = actions[1],
              firstBuyer != otherBuyer else {
            throw WalkthroughFailure(description: "Expected both purchases to start before either approval.")
        }
        try await protectedOffice.send(actions[0])
        do {
            try await protectedOffice.send(actions[1])
            throw WalkthroughFailure(description: "The second purchase took a seat that was already held.")
        } catch GeneratedMachineError.noMatchingSuccessor {
            let held = await protectedOffice.state
            guard held.pending == [firstBuyer], held.booked.isEmpty else {
                throw WalkthroughFailure(description: "Rejecting the second hold changed the office state.")
            }
        }
        try await protectedOffice.send(.approve(buyer: firstBuyer))
        let booked = await protectedOffice.state
        guard booked.booked == [firstBuyer], booked.pending.isEmpty else {
            throw WalkthroughFailure(description: "Expected only the first buyer to be booked.")
        }
        print("The same schedule was stopped at buyer \(otherBuyer)'s request. Buyer \(firstBuyer) kept the seat.")

        try export(configuration: withoutReservation, directory: "without-reservation")
        try export(configuration: withReservation, directory: "with-reservation")
    }

    private static func check(_ start: TicketOffice.Machine) throws -> NativeCheckReport<TicketOffice.Machine> {
        try start.checkReport(properties: [.oneSeat], checkDeadlock: false, maximumStates: 32)
    }

    private static func export(configuration: TicketOffice.Configuration, directory: String) throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("TicketOffice.swift")
        let office = try CompiledModel(contentsOf: source, declarationNamed: "TicketOffice")
        let selection = TicketOffice.Machine.ValidationScenario.run(
            "ticket", configuration: configuration, checking: [.oneSeat], deadlock: nil
        )
        let bundle = try office.render(validation: selection).tlaBundle
        guard let cfg = bundle.root.cfg else {
            throw WalkthroughFailure(description: "Expected the selected TLC configuration.")
        }
        let output = URL(fileURLWithPath: "TicketOfficeExports").appendingPathComponent(directory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for file in bundle.files {
            try file.tla.write(to: output.appendingPathComponent(file.name + ".tla"), atomically: true, encoding: .utf8)
        }
        try cfg.write(to: output.appendingPathComponent(bundle.root.name + ".cfg"), atomically: true, encoding: .utf8)
        print("Exported the module and selected CFG to \(output.path).")
    }
}
