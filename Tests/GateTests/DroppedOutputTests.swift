import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct DroppedOutputTests {
    @Test(arguments: [
        ("10 / divisor", true),
        ("10", false),
    ])
    func aDroppedOutputStillEvaluatesItsPayload(payload: String, traps: Bool) throws {
        let authored = """
            @Outputs enum DroppedOutputEvent {
                case announced(value: Int)
                case retained(value: Int)
            }

            @TLAModel(outputs: DroppedOutputEvent.self)
            struct DroppedOutputSender {
                private(set) var divisor = 0
                private(set) var attempted = false

                @Action mutating func announce() throws {
                    try #when(!attempted)
                    outputs.announced(value: \(payload))
                    attempted = true
                }

                @Action mutating func retain() {
                    divisor = 1
                    outputs.retained(value: 7)
                }
            }

            @TLAModel struct DroppedOutputOwner {
                @Linked var emitter = DroppedOutputSender()
                private(set) var received = 0

                @Action mutating func announce() throws { try $emitter.send(.announce) }
                @Action mutating func retain() throws { try $emitter.send(.retain) }

                @Outputs(of: \\Self.$emitter)
                private mutating func receive(_ notice: DroppedOutputEvent) {
                    switch notice {
                    case .announced: break
                    case .retained(let value): received = value
                    }
                }
            }
            """
        let result = Gate.check(source: authored, file: "DroppedOutputOwner.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let owner = try #require(result.models.first { $0.name.swift == "DroppedOutputOwner" })
        let inbox = try #require(owner.fields.first { $0.name.swift == "$emitter.inbox" })
        let outbox = try #require(owner.fields.firstIndex { $0.name.swift == "$emitter.outbox" })
        let emitter = try #require(owner.fields.firstIndex { $0.name.swift == "$emitter" })
        let action = try #require(owner.actions.first { $0.name.swift == "$emitter.receive" })
        guard case .array(.enumeration(let inputs)) = inbox.type,
              case .array(.enumeration(let outputs)) = owner.fields[outbox].type else {
            Issue.record("Expected the linked member's physical input and output queues.")
            return
        }
        let announce = try #require(inputs.cases.firstIndex { $0.name == "announce" })
        let branch = try #require(action.body.first { statement in
            guard case .branch(let test, _, _, _) = statement, case .isCase(_, let tag) = test.kind else { return false }
            return tag == announce
        })
        guard case .branch(_, let dropped, let retained, _) = branch else {
            Issue.record("Expected the receiver's branch for announce.")
            return
        }

        // The sender's guard and subsequent state write still belong to its turn.
        #expect(dropped.contains { statement in
            if case .when = statement { return true }
            return false
        })
        #expect(dropped.contains { $0.writtenFields.contains(emitter) })
        #expect(!dropped.contains { $0.writtenFields.contains(outbox) })

        let enqueue = try #require(retained.first { $0.writtenFields.contains(outbox) })
        guard case .assign(_, let append, _) = enqueue,
              case .apply(.arrayAppending, let operands) = append.kind, operands.count == 2,
              case .enumCase(let tag, _) = operands[1].kind else {
            Issue.record("Expected a retained output appended to the physical outbox.")
            return
        }
        #expect(outputs.cases[tag].name == "retained")

        let module = try owner.exported()
        let defined = try #require(module.tla.components(separatedBy: "\n\n").first {
            $0.hasPrefix("emitter_receive_defined ==")
        })
        #expect(defined.contains("emitter.divisor /= 0") == traps, "\(defined)")
        #expect(module.configuration.contains("INVARIANT emitter_receive_defined\n"))
    }
}
