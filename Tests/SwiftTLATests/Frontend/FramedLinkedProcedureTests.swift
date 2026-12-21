import Foundation
import SwiftTLAExport
import Testing
import enum SwiftTLAGateCore.Gate
@testable import SwiftTLA

struct FramedLinkedProcedureTests {
    private typealias Machine = FramedProcedureOwner.Machine

    @Test func aProcedureWithOnlyImplicitTurnsKeepsItsFrame() throws {
        let fixture = testSourceFile("FramedLinkedProcedureFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: fixture, encoding: .utf8), file: fixture.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let client = try #require(result.models.first { $0.name.swift == "FramedProcedureClient" })
        let plan = try #require(client.processes.first?.plan)
        try #require(plan.turns.count == 4)
        #expect(plan.turns[0].action == "begin")
        #expect(plan.turns[3].action == "finish")
        for turn in plan.turns[1...2] {
            #expect(turn.isImplicit)
            #expect(turn.frame?.procedure == "Measure")
            #expect(turn.frame?.resume == 3)
            #expect(turn.action == "procedure.Measure.\(turn.sourceLabel)")
        }
        let call = try #require(plan.turns[1].call)
        #expect(call.role == "endpoint")
        #expect(call.operation == "measure")
        #expect(call.arguments.map(\.type) == [.int])
        #expect(plan.turns[2].call == nil)

        let owner = try #require(result.models.first { $0.name.swift == "FramedProcedureOwner" })
        let tla = try owner.exported().tla
        #expect(tla.contains("device_receive"))
        #expect(tla.contains("client_finish"))
    }

    @Test func aDeliveredResultResumesItsProcedureBeforeTheCallerFinishes() throws {
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        var machine = try Machine.makeMachine()
        func advance() throws {
            let steps = try machine.steps(checking: &context)
            try #require(steps.count == 1)
            let step = try #require(steps.first)
            machine = step.machine
        }

        try advance() // begin
        #expect(try machine._systemModel().client.value == 1)
        #expect(try !machine._systemModel().client.finished)

        try advance() // the implicit request turn in Measure
        let request = try #require(machine.snapshot.queues.flatMap { $0 }.first)
        let address = try #require(request.address)
        #expect(address.operation == "measure")
        #expect(address.service == "endpoint")
        #expect(address.path == ["client"])
        #expect(address.site == 1)

        try advance() // the linked action
        let reply = try #require(machine.snapshot.queues.flatMap { $0 }.first)
        #expect(reply.address == address)
        #expect(try reply.value(as: Int.self) == 6)
        #expect(try machine._systemModel().client.value == 1)

        try advance() // delivery fills the result storage
        #expect(machine.snapshot.queues.allSatisfy(\.isEmpty))
        #expect(try machine._systemModel().client.value == 1)
        #expect(try !machine._systemModel().client.finished)

        try advance() // the implicit resumption in Measure
        #expect(try machine._systemModel().client.value == 6)
        #expect(try !machine._systemModel().client.finished)

        try advance() // the caller's finish step
        #expect(try machine._systemModel().client.value == 6)
        #expect(try machine._systemModel().client.finished)
    }
}
