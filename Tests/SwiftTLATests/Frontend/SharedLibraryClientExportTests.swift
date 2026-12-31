import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import TLAPlusParser
import TLAPlusSyntax

/// Compile the external client's actual sources and direct library dependencies.
struct SharedLibraryClientExportTests {
    private typealias Source = (file: String, source: String)

    private func read(_ path: String) throws -> Source {
        let file = testSourceFile("../Fixtures/SharedLibraryClient/" + path)
        return (file.path, try String(contentsOf: file, encoding: .utf8))
    }

    private func check(
        phase: Bool = true, includePolicy: Bool = true, otherFirst: Bool? = nil, invertPolicy: Bool = false
    ) throws -> Gate.Result {
        let folder = "Tests/SharedLibraryClientTests/"
        let other = try read("Sources/OtherPhaseLibrary/SharedPhase.swift")
        var models = try read(folder + "SharedPhaseModels.swift")
        var policy = try read("Sources/SharedPhaseLibrary/AdmissionPolicy.swift")
        if invertPolicy { policy.source = policy.source.replacingOccurrences(of: "!locked", with: "locked") }
        var shared = includePolicy ? [policy] : []
        if phase { shared.append(try read("Sources/SharedPhaseLibrary/SharedPhase.swift")) }
        var libraries: [String: [Source]] = [:]
        if let otherFirst {
            let imports = ["import OtherPhaseLibrary", "import SharedPhaseLibrary"]
            let ordered = otherFirst ? imports : Array(imports.reversed())
            models.source = models.source.replacingOccurrences(of: "import SharedPhaseLibrary", with: ordered.joined(separator: "\n"))
            if otherFirst { libraries["OtherPhaseLibrary"] = [other] }
            libraries["SharedPhaseLibrary"] = shared
            if !otherFirst { libraries["OtherPhaseLibrary"] = [other] }
        } else {
            libraries["SharedPhaseLibrary"] = shared
            libraries["OtherPhaseLibrary"] = [other]
        }
        let inputs = try [models, read(folder + "PolicyGate.swift"), read(folder + "SharedLibraryClientTests.swift")]
        return Gate.check(sources: inputs, libraries: libraries)
    }

    @Test func authoredSourceRequiresTheSharedPhaseLink() throws {
        let missing = try check(phase: false)
        #expect(missing.models.map(\.name.swift) == ["PolicyGate"])
        let issues = missing.diagnostics.filter { $0.message.contains("The type `SharedPhase`") }
        #expect(issues.count == 2)
        #expect(issues.allSatisfy { $0.span.file.hasSuffix("/SharedPhaseModels.swift") })
    }

    @Test func thePolicyCallRequiresItsLibraryDeclaration() throws {
        let missing = try check(includePolicy: false)
        #expect(missing.models.map(\.name.swift) == ["AdmissionGate", "ReleaseGate"])
        let issue = try #require(missing.diagnostics.first)
        #expect(issue.span.file.hasSuffix("/PolicyGate.swift"))
        #expect(issue.message.contains("`AdmissionPolicy`"))
    }

    @Test func aLocalValueHidesAnImportedTypeForPropertiesAndCalls() throws {
        let phase = try read("Sources/SharedPhaseLibrary/SharedPhase.swift")
        let source = """
            import SharedPhaseLibrary
            @TLAModel struct LocalNames {
                private(set) var count = 0
                @Action mutating func tick() throws {
                    let SharedPhase = Set([1, 2])
                    try #when(SharedPhase.contains(count + 1))
                    count = SharedPhase.count
                }
            }
            """
        let result = Gate.check(sources: [("LocalNames.swift", source)], libraries: ["SharedPhaseLibrary": [phase]])
        let output = try action("LocalNames", named: "tick", in: result)
        #expect(output.body == "LET SharedPhase == {1, 2} IN count + 1 \\in SharedPhase /\\ count' = Cardinality(SharedPhase)")
    }

    @Test(arguments: [true, false])
    func conflictingShortNamesAreDiagnosedInEitherLinkOrder(otherFirst: Bool) throws {
        let result = try check(otherFirst: otherFirst)
        #expect(result.models.map(\.name.swift) == ["PolicyGate"])
        let issues = result.diagnostics.filter { $0.message.contains("Ambiguous linked Swift type 'SharedPhase'.") }
        #expect(issues.count == 2)
        #expect(issues.allSatisfy { $0.message.contains("OtherPhaseLibrary.SharedPhase, SharedPhaseLibrary.SharedPhase") })
    }

    private func action(_ model: String, named action: String, in result: Gate.Result) throws -> (module: String, body: String) {
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let checked = try #require(result.models.first { $0.name.swift == model })
        let selected = try #require(checked.actions.first { $0.name.swift == action })
        #expect(selected.parameters.isEmpty)
        let exported = try checked.exported()
        let name = try #require(exported.identifiers.actions.first { $0.value == action }?.key.text)
        let file = Parser.parse(source: exported.tla)
        try #require(!file.hasError)
        let definitions = file.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }.filter { $0.definedName == name }
        try #require(definitions.count == 1)
        return (exported.tla, try #require(definitions.first).body.trimmedDescription)
    }

    @Test func bothActionsUseTheSameFormalPhaseValues() throws {
        let result = try check()
        #expect(result.models.map(\.name.swift) == ["AdmissionGate", "ReleaseGate", "PolicyGate"])
        for (model, step, before, after) in [("AdmissionGate", "admit", "Ready", "Engaged"), ("ReleaseGate", "release", "Engaged", "Ready")] {
            let output = try action(model, named: step, in: result)
            #expect(output.module.contains("\nInit == phase = \"\(before)\"\n"))
            #expect(output.body == "/\\ phase = \"\(before)\"\n    /\\ phase' = \"\(after)\"")
        }
    }

    @Test(arguments: [false, true])
    func linkedPolicyDeterminesExportedAdmission(invertPolicy: Bool) throws {
        let result = try check(invertPolicy: invertPolicy)
        let output = try action("PolicyGate", named: "evaluateAdmission", in: result)
        let helper = try #require(output.module.split(separator: "\n").first { $0.hasPrefix("AdmissionPolicy_permits(") })
        let definition = try #require(helper.wholeMatch(of:
            #/AdmissionPolicy_permits\((\w+),\s*(\w+)\) == IF (\w+) THEN (~?)(\w+) ELSE FALSE/#))
        #expect(definition.1 == definition.3)
        #expect(definition.2 == definition.5)
        #expect(definition.4 == (invertPolicy ? "" : "~"))
        #expect(output.body == "/\\ admitted' = AdmissionPolicy_permits(ready, locked)\n    /\\ UNCHANGED <<ready, locked>>")
    }
}
