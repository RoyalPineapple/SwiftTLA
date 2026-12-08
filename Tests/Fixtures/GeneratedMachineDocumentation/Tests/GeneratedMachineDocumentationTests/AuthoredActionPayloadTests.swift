import Foundation
import SwiftTLA
import SwiftTLANativeCompiler
import Testing

struct AuthoredActionPayloadTests {
    @Test func sendsRecordWithEnumField() throws {
        let starts = try SubmissionModel.initialMachines()
        try #require(starts.map(\.state.lastAttempt) == [0])
        let start = try #require(starts.first)
        var edges = Set<String>()
        for source in [0, 7] {
            var machine = start
            if source == 7 { try machine.send(.submit(request: .init(kind: .read, attempt: 7))) }
            let transitions = try machine.successors()
            try #require(transitions.count == 2)
            for kind in SubmissionModel.Action.Kind.allCases {
                let action = SubmissionModel.Action.submit(request: .init(kind: kind, attempt: 7))
                var live = machine
                try live.send(action)
                let successor = try #require(transitions.first { $0.action == action })
                #expect(successor.machine.snapshot == live.snapshot)
                #expect(live.state.lastAttempt == 7)
                let call = try live.formalCall(for: action)
                #expect(call == FormalActionCall(name: "Submit", arguments: [
                    .record(["kind": .string(kind.rawValue), "attempt": .int(7)])
                ]))
                edges.insert("\(source)\t\(call)\t\(live.state.lastAttempt)")
            }
        }
        Attachment.record(Array(edges.sorted().joined(separator: "\n").utf8), named: "Submission-edges.tsv")
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("AuthoredActionPayloadFixture.swift")
        let module = try CompiledModel(contentsOf: path, declarationNamed: "SubmissionModel").render().tlaBundle.root
        Attachment.record(Array(module.tla.utf8), named: module.name + ".tla")
        Attachment.record(Array(try #require(module.cfg).utf8), named: module.name + ".cfg")
    }
}
