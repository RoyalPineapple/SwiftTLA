import Foundation
import SwiftTLA
import SwiftTLACompiler
import SwiftTLAGateCore
import Testing

struct BoundChildPolicyTests {
    /// The receiver carries policies via its own machine. Both payload FIFOs
    /// start directly, so an unsupported check there must block native emission.
    @Test(arguments: [
        ("@Constraint var emptyAtAdmission: Bool { pending.count == 0 }", "inbox.emptyAtAdmission"),
        ("@Assumption var validCapacity: Bool { capacity >= 0 }", "inbox")
    ])
    func holderNeverDiscardsChildPolicy(_ payloadCheck: String, _ path: String) throws {
        let sources = packageRoot().appendingPathComponent("Tests/Fixtures/RenamedHolder/Sources")
        func checked(_ receiverCheck: String, _ leafCheck: String) throws -> Gate.Result {
            func source(_ file: String, before marker: String, adding check: String) throws -> (file: String, source: String) {
                let url = sources.appendingPathComponent(file)
                var text = try String(contentsOf: url, encoding: .utf8)
                let offset = try #require(text.range(of: marker)?.lowerBound)
                text.insert(contentsOf: check + "\n    ", at: offset)
                return (url.path, text)
            }
            let client = try source("DoorClient/Inventory.swift", before: "@Invariant var nonnegative", adding: receiverCheck)
            let library = try source("RelayKit/FIFO.swift", before: "@Invariant var bounded", adding: leafCheck)
            let gate = Gate.check(sources: [client], libraries: ["RelayKit": [library]])
            try #require(gate.diagnostics.isEmpty, "\(gate.diagnostics)")
            try #require(gate.bindings.contains { $0.alias.name == "Stockroom" })
            return gate
        }

        let receiverCheck = """
            @Constraint var unchanged: Bool { encoded == initial }
            @Assumption var validStock: Bool { initial >= 3 }
            """
        let accepted = try checked(receiverCheck, "")
        let model = try #require(accepted.models.first { $0.name.swift == "Stockroom" })
        #expect(model.claims.contains { $0.name.swift == "receiver.unchanged" && $0.role == .constraint })
        #expect(model.claims.contains { $0.name.swift == "receiver.validStock" && $0.role == .assumption })
        let source = try SwiftBackend.machineBindings(accepted, clientModule: "DoorClient")
        #expect(source.contains("Inventory._checkerSubject"))
        #expect(source.contains("Inventory._initialValues("))
        // Repointing an alias after generation must break the actual projection.
        #expect(source.contains("let value: Stockroom = model"))

        let rejected = try checked(receiverCheck, payloadCheck)
        do {
            _ = try SwiftBackend.machineBindings(rejected, clientModule: "DoorClient")
            Issue.record("The direct payload start discarded \(payloadCheck)")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message.contains(path), "\(error)")
        }
    }
}
