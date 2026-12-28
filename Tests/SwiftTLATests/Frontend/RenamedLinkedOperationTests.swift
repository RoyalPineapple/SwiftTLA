import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLAExport
import Testing
import enum SwiftTLAGateCore.Gate
@testable import CheckFixtures
@testable import SwiftTLA

struct RenamedLinkedOperationTests {
    private typealias Machine = RenamedLinkedOwner.Machine
    private static let fixture = testSourceFile("../CheckFixtures/RenamedLinkedOperationFixtures.swift")

    @Test func declarationRetainsTheTypedSourceOperationAndNamedContinuation() throws {
        let source = try String(contentsOf: Self.fixture, encoding: .utf8)
        let declarations = Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
        let client = try #require(declarations.first { $0.name.text == "RenamedForwardedClient" })
        let checked = Gate.check(declaration: client)
        #expect(checked.diagnostics.isEmpty)
        let process = try #require(checked.processes.first)
        let plan = try #require(process.plan)
        #expect(process.name.tla == "ReadMeasurement")
        #expect(plan.turns.count == 2)
        let turn = try #require(plan.turns.first)
        let call = try #require(turn.call)
        let sourceCall = try #require(checked.linkedCalls[turn.name])
        #expect(call.role == "endpoint")
        #expect(call.sourceOperation == "measure")
        #expect(sourceCall.serviceType.trimmedDescription == "RenamedLinkedService")
        #expect(sourceCall.returnTypeSyntax.trimmedDescription == "RenamedLinkedService._LinkedResult_measure")
        #expect(plan.locals.first { $0.field == call.result }?.type == .int)
        #expect(plan.turns[1].sourceLabel == "PublishReading")
        #expect(plan.turns[1].inputs.map(\.name) == ["value"])
    }

    @Test func aFullModuleResolvesTheFormalActionWithoutChangingTheServiceRole() throws {
        let source = try String(contentsOf: Self.fixture, encoding: .utf8)
        let result = Gate.check(source: source, file: Self.fixture.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let service = try #require(result.models.first { $0.name.swift == "RenamedLinkedService" })
        #expect(service.actions.first?.name.tla == "RecordSample")
        let direct = try #require(result.models.first { $0.name.swift == "RenamedDirectCaller" })
        let plan = try #require(direct.processes.first?.plan)
        let call = try #require(plan.turns.first?.call)
        #expect(call.role == "endpoint")
        #expect(call.action.swift == "measure")
        #expect(call.action.tla == "RecordSample")
        #expect(call.operation == "RecordSample")
        #expect(call.sourceOperation == "measure")
        #expect(call.arguments.map(\.type) == [.int])
        #expect(plan.locals.first { $0.field == call.result }?.type == .int)
        let owner = try #require(result.models.first { $0.name.swift == "RenamedLinkedOwner" })
        let inbox = try #require(owner.fields.first { $0.name.swift == "$device.inbox" })
        guard case .array(.enumeration(let inputs)) = inbox.type,
              let request = inputs.cases.first(where: { $0.name == "measure" }),
              case .enumeration(let addresses)? = request.fields.first(where: { $0.name == "_caller" })?.type else {
            Issue.record("Expected a directed measurement request")
            return
        }
        #expect(addresses.cases.map(\.name) == ["client.ReadMeasurement.0"])
        let tla = try owner.exported().tla
        #expect(tla.contains("device_receive"))
        #expect(tla.contains("device_inbox' = Append(device_inbox, [measure |->"))
        #expect(tla.contains("_return_measure |->"))
        #expect(tla.contains("client_PublishReading"))
    }

    private func advance(_ machine: Machine, checking context: inout CheckingContext<Machine.CheckingRegisters>) throws -> Machine {
        let steps = try machine.steps(checking: &context)
        try #require(steps.count == 1)
        let step = try #require(steps.first)
        return step.machine
    }

    @Test func theCompiledClientReceivesTheRenamedOperationThroughItsBoundRole() throws {
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        let start = try Machine.makeMachine()
        let sent = try advance(start, checking: &context)
        let request = try #require(sent.snapshot.queues.flatMap { $0 }.first)
        let address = try #require(request.address)
        #expect(address.operation == "RecordSample")
        #expect(address.service == "endpoint")
        #expect(address.process == "ReadMeasurement")
        #expect(address.path == ["client"])
        #expect(address.hops.first?.requirement == "endpoint")
        #expect(address.site == 0)
        let served = try advance(sent, checking: &context)
        let reply = try #require(served.snapshot.queues.flatMap { $0 }.first)
        #expect(reply.baseName == "_return_RecordSample")
        #expect(reply.address == address)
        #expect(try reply.value(as: Int.self) == 6)
        #expect(try !served._systemModel().client.answered)
        let delivered = try advance(served, checking: &context)
        let queuesEmpty = delivered.snapshot.queues.allSatisfy(\.isEmpty)
        #expect(queuesEmpty)
        #expect(try !delivered._systemModel().client.answered)
        #expect(try delivered._systemModel().client.recorded == 0)
        let resumed = try advance(delivered, checking: &context)
        let model = try resumed._systemModel()
        #expect(model.client.recorded == 6)
        #expect(model.client.answered)
    }
}
