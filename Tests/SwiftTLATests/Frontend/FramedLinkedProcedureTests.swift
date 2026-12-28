import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLAExport
import Testing
import enum SwiftTLAGateCore.Gate
@testable import CheckFixtures
@testable import SwiftTLA

struct FramedLinkedProcedureTests {
    private typealias Machine = FramedProcedureOwner.Machine

    @Test func aProcedureWithOnlyImplicitTurnsKeepsItsFrame() throws {
        let fixture = testSourceFile("../CheckFixtures/FramedLinkedProcedureFixtures.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let declarations = Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
        let client = try #require(declarations.first { $0.name.text == "FramedProcedureClient" })
        let checked = Gate.check(declaration: client)
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let process = try #require(checked.processes.first, "\(checked.unresolved)")
        let plan = try #require(process.plan)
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

        let result = Gate.check(source: source, file: fixture.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let owner = try #require(result.models.first { $0.name.swift == "FramedProcedureOwner" })
        let carried = try #require(owner.processes.first { $0.name.swift == "client.run" })
        #expect(carried.positions == process.positions)
        let exported = try owner.exported()
        let actions = carried.steps.map { exported.identifiers.orderedActions[$0].text }
        #expect(actions == process.positions.cases.dropLast().map { "client_" + $0.text })
        #expect(actions.first == "client_begin")
        #expect(actions.last == "client_finish")
        #expect(exported.identifiers.actions.first { $0.value == "$device.receive" }?.key.text == "device_receive")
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
        let queuesDrained = machine.snapshot.queues.allSatisfy(\.isEmpty)
        #expect(queuesDrained)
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
