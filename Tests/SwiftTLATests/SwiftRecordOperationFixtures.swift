import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

func swiftRecordModel(target: String = "packet", replacement: String = "Packet(count: saved.count + 1, ready: true)") throws -> MacroCompilation {
    let source = Parser.parse(source: """
        struct RecordMachine {
            struct Packet: Hashable, Sendable { let count: Int; let ready: Bool }
            struct Other: Hashable, Sendable { let count: Int; let ready: Bool }
            struct State { var packet: Packet = Packet(count: 0, ready: false) }
            enum Step: String, CaseIterable, Sendable { case advance, Terminating }
            static var spec: TLASpec {
                #spec(State.self, actions: Step.self, named: "Records") { state in
                    let records = Algorithm(label: "Records") {
                        Do(Step.advance) {
                            let saved = state.packet
                            Assign(state.\(target), to: \(replacement))
                            Stop()
                        }
                    }
                    records
                    Invariant("Bounded") { state.packet.count <= 1 }
                }
            }
        }
        """)
    let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
    return try TLASpecVerifier.parseAndVerify(model)
}
