import SwiftTLACheckedModel
import Testing

@Suite("Compiler boundary diagnostics")
struct CompilerBoundaryDiagnosticTests {
    /// An enum with payloads is model state when it declares Hashable, so Swift derives its structural equality.
    @Test("Payload enum state requires Hashable and is refused at the property that holds it", arguments: [false, true])
    func payloadEnumStateRequiresHashable(declaresHashable: Bool) throws {
        let source = """
        @TLAModel
        struct PayloadModel {
            enum Message\(declaresHashable ? ": Hashable" : "") { case payload(Int) }
            private(set) var message: Message = Message.payload(1)
        }
        """
        guard declaresHashable else {
            // Swift hashes the author's struct, so the gate refuses the state that holds the enum, at its property.
            #expect(targetRefusals(in: source) == [GateRefusal(.unhashableState, line: 4)])
            return
        }
        let checked = try checkedModel(source: source, declaration: "PayloadModel")
        let field = try #require(checked.fields.first { $0.name.swift == "message" })
        guard case .enumeration(let message) = field.type else {
            Issue.record("message has type \(field.type)")
            return
        }
        #expect(message.name == "Message")
    }
}
