import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

struct LinkedActionLabelsTests {
    private static func source(label: String, arguments: String) -> String {
        """
        @TLAModel struct NumberService {
            private(set) var stored = 0
            @TLAName("RecordSample") @Action mutating func `switch`(@In(1...2) _ `amount`: Int, @In(3...4) \(label) renamed: Int) -> Int {
                stored += `amount`
                return stored + renamed
            }
        }
        @TLAModel struct DirectClient {
            @Linked var endpoint = NumberService()
            private(set) var recorded = 0
            @Process private mutating func read() async throws {
                recorded = try await endpoint.`switch`(\(arguments))
            }
        }
        @TLAModel struct InjectedClient {
            @Linked var endpoint: NumberService
            private(set) var recorded = 0
            @TLAName("ReadSample") @Process private mutating func read() async throws {
                recorded = try await endpoint.`switch`(\(arguments))
            }
        }
        @TLAModel struct NumberOwner {
            @Linked var device = NumberService()
            @Owned private(set) var client = InjectedClient(endpoint: \\Self.$device)
        }
        """
    }

    @Test(arguments: [
        ("by", "2, by: 3"),
        ("`by`", "2, by: 3"),
        ("by", "2, `by`: 3"),
        ("`repeat`", "2, `repeat`: 3")
    ])
    func escapedNamesResolveToTheTypedAction(_ label: String, _ arguments: String) throws {
        let source = Self.source(label: label, arguments: arguments)
        let checked = Gate.check(source: source, file: "NumberOwner.swift")
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let service = try #require(checked.models.first { $0.name.swift == "NumberService" })
        let action = try #require(service.actions.first)
        #expect(action.name.unescapedSwift == "switch")
        #expect(action.name.tla == "RecordSample")
        #expect(action.parameters.map(\.name.unescapedSwift) == ["amount", "renamed"])
        #expect(action.parameters.map(\.type) == [.int, .int])
        #expect(action.result?.type == .int)

        let direct = try #require(checked.models.first { $0.name.swift == "DirectClient" })
        let plan = try #require(direct.processes.first?.plan)
        let call = try #require(plan.turns.first?.call)
        #expect(call.role == "endpoint")
        #expect(call.action == action.name)
        #expect(call.operation == "RecordSample")
        #expect(call.sourceOperation == "switch")
        #expect(call.arguments.map(\.type) == [.int, .int])
        let bytes = Array(source.utf8)
        #expect(call.arguments.map { String(decoding: bytes[$0.span.utf8], as: UTF8.self) } == ["2", "3"])
        #expect(plan.locals.first { $0.field == call.result }?.type == .int)

        let owner = try #require(checked.models.first { $0.name.swift == "NumberOwner" })
        let inbox = try #require(owner.fields.first { $0.name.swift == "$device.inbox" })
        let outbox = try #require(owner.fields.first { $0.name.swift == "$device.outbox" })
        guard case .array(.enumeration(let inputs)) = inbox.type,
              let request = inputs.cases.first(where: { $0.name == "switch" }),
              case .enumeration(let addresses)? = request.fields.last?.type,
              case .array(.enumeration(let outputs)) = outbox.type,
              let response = outputs.cases.first(where: { $0.name == "_return_switch" }) else {
            Issue.record("Expected the bound service's typed request and reply")
            return
        }
        #expect(request.fields.dropLast().map(\.type) == [.int, .int])
        #expect(request.fields.last?.name == "_caller")
        #expect(addresses.cases.map(\.name) == ["client.ReadSample.0"])
        #expect(response.fields.first?.type == .int)
        #expect(response.fields.last?.type == .enumeration(addresses))
    }

    @Test(arguments: [
        ("amount: 2, by: 3", "Pass the linked action's labeled input without another await."),
        ("2, renamed: 3", "Pass the linked action's labeled input without another await."),
        ("2, by: 3, 4", "Pass one value for each input of the linked action.")
    ])
    func invalidCallLabelsAndArityAreRefused(_ arguments: String, _ message: String) throws {
        let source = Self.source(label: "`by`", arguments: arguments)
        let checked = Gate.check(source: source, file: "NumberOwner.swift")
        #expect(checked.models.contains { $0.name.swift == "NumberService" })
        #expect(!checked.models.contains { $0.name.swift == "DirectClient" || $0.name.swift == "NumberOwner" })
        let diagnostics = checked.diagnostics.filter { $0.message == message }
        #expect(diagnostics.count >= 1, "\(checked.diagnostics)")
    }
}
