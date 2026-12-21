import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

struct InjectedSendGateTests {
    private static let source = """
        @TLAModel struct NumberService {
            private(set) var stored = 0
            @Action mutating func submit(@In(1...3) value: Int) { stored = value }
            @Action mutating func reserve(@In(1...3) value: Int) -> Int { return stored + value }
        }
        @TLAModel struct NumberClient {
            @Linked var endpoint: NumberService
            private(set) var requested = false
            @Action mutating func request(@In(1...2) sample: Int) throws {
                if sample == 1 {
                    let payload = sample + 1
                    try $endpoint.send(.submit(value: payload))
                    requested = true
                }
            }
        }
        @TLAModel struct NumberOwner {
            @Linked var service = NumberService()
            @Owned private(set) var client = NumberClient(endpoint: \\Self.$service)
            @Action mutating func request(@In(1...2) sample: Int) throws {
                try client.request(sample: sample)
            }
        }
        """

    @Test func requiredValueActionMustBeAwaited() throws {
        let source = Self.source.replacingOccurrences(of: ".submit(value: payload)", with: ".reserve(value: payload)")
        let checked = Gate.check(source: source, file: "NumberOwner.swift")
        let error = try #require(checked.diagnostics.first { $0.message == "A linked value action must be awaited by a process." })
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == ".reserve(value: payload)")
        #expect(!checked.models.contains { $0.name.swift == "NumberOwner" })
    }

    @Test func conditionalSendKeepsItsTypedLocalAtThePhysicalInbox() throws {
        let checked = Gate.check(source: Self.source, file: "NumberOwner.swift")
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let model = try #require(checked.models.first { $0.name.swift == "NumberOwner" })
        let action = try #require(model.actions.first { $0.name.swift == "request" })
        let inbox = try #require(model.fields.firstIndex { $0.name.swift == "$service.inbox" })
        guard case .array(.enumeration(let inputs)) = model.fields[inbox].type,
              case .when = action.body.last,
              case .branch(let test, let yes, let no, _) = action.body.dropLast().last,
              case .local(let local, let value, _) = yes.first else {
            Issue.record("Expected the sending branch and its bound payload before the inbox capacity check")
            return
        }
        #expect(test.type == .bool)
        #expect(no.isEmpty)
        #expect(value.type == .int)
        #expect(model.locals[local.index].name.swift == "payload")
        let send = try #require(yes.first { statement in
            if case .assign(let field, _, _) = statement { return field.index == inbox }
            return false
        })
        guard case .assign(_, let append, _) = send,
              case .apply(.arrayAppending, let operands) = append.kind, operands.count == 2,
              case .field(let queue) = operands[0].kind,
              case .enumCase(let tag, let payload) = operands[1].kind,
              payload.count == 1, case .local(let argument) = payload[0].kind else {
            Issue.record("Expected one typed input appended to the owner's queue")
            return
        }
        #expect(queue.index == inbox)
        #expect(operands[1].type == .enumeration(inputs))
        #expect(inputs.cases[tag].name == "submit")
        #expect(inputs.payload(tag).map(\.type) == [.int])
        #expect(payload[0].type == .int)
        #expect(argument == local)
    }
}
