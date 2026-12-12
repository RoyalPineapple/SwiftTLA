import Foundation
import OtherPhaseLibrary
import SharedPhaseLibrary
import SwiftTLA
import SwiftTLANativeCompiler
import Testing

struct SharedLibraryClientTests {
    private typealias Phase = SharedPhaseLibrary.SharedPhase
    private let source = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("SharedPhaseModels.swift")

    @Test func admissionConsumesSharedPhase() throws {
        var machine = try AdmissionGate.Machine.makeMachine()
        #expect(machine.state.phase == Phase.available)
        #expect(try machine.isEnabled(.admit))
        try machine.send(.admit)
        #expect(machine.state.phase == Phase.occupied)
        #expect(try !machine.isEnabled(.admit))

        try expectExport("AdmissionGate", action: "admit", before: "Ready", after: "Engaged")
    }

    @Test func releaseConsumesTheSameSharedPhase() throws {
        var machine = try ReleaseGate.Machine.makeMachine()
        #expect(machine.state.phase == Phase.occupied)
        #expect(try machine.isEnabled(.release))
        try machine.send(.release)
        #expect(machine.state.phase == Phase.available)
        #expect(try !machine.isEnabled(.release))

        try expectExport("ReleaseGate", action: "release", before: "Engaged", after: "Ready")
    }

    @Test func authoredSourceRequiresTheSharedPhaseLink() throws {
        let text = try String(contentsOf: source, encoding: .utf8)
        do {
            _ = try CompiledModel(source: text, declarationNamed: "AdmissionGate", fileName: source.path).render()
            Issue.record("Expected the source compiler to reject the missing SharedPhase linkage")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "nativeMachine.types.SharedPhase")
            #expect(diagnostic.actual == "unregistered Swift type SharedPhase")
        }
    }

    @Test func conflictingShortNamesAreDiagnosedInEitherLinkOrder() throws {
        let types: [any TLALinked.Type] = [Phase.self, OtherPhaseLibrary.SharedPhase.self]
        for order in [types, Array(types.reversed())] {
            do {
                _ = try CompiledModel(contentsOf: source, declarationNamed: "AdmissionGate",
                    linked: TLAStandardLibrary.linked + order).render()
                Issue.record("Expected an ambiguity for the two linked declarations of SharedPhase")
            } catch {
                let message = String(describing: error)
                #expect(message.contains("Ambiguous linked Swift type 'SharedPhase'."))
                #expect(message.contains("OtherPhaseLibrary.SharedPhase, SharedPhaseLibrary.SharedPhase"))
            }
        }
    }

    private func expectExport(_ model: String, action: String, before: String, after: String) throws {
        let compiled = try CompiledModel(contentsOf: source, declarationNamed: model,
            linked: TLAStandardLibrary.linked + [Phase.self])
        let rendered = try compiled.render()
        let expectedAction = try #require(rendered.actions.first { $0.sourceName == action && $0.arguments.isEmpty })
        let lines = rendered.tlaBundle.root.tla.split(separator: "\n", omittingEmptySubsequences: false)
        let initLine = try #require(lines.firstIndex { $0.hasPrefix("Init ==") })
        let initial = lines[initLine...].prefix { !$0.isEmpty }.joined(separator: "\n")
        let phase = try #require(initial.firstMatch(of: #/\bphase = "([^"]*)"/#))
        #expect(phase.1 == before)

        let clause = try #require(lines.first { $0.hasPrefix("\(expectedAction.renderedName) == ") })
        let write = try #require(clause.firstMatch(of: #/\bphase' = ([A-Za-z_][A-Za-z_0-9]*|"[^"]*")(?=\s*(?:\)|/\\|$))/#))
        let expected = "\"\(after)\""
        if write.1.first == "\"" {
            #expect(write.1 == expected)
        } else {
            #expect(clause[..<write.range.lowerBound].contains("LET \(write.1) == \(expected) IN "))
        }
    }
}
