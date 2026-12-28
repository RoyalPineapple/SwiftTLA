import Foundation
import SwiftTLAGateCore
import Testing
import SwiftParser
import SwiftSyntax

struct TypedForwardingTests {
    private func forwardingSources() throws -> (client: (file: String, source: String), template: (file: String, source: String)) {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/RenamedHolder/Sources")
        func source(_ name: String) throws -> (file: String, source: String) {
            let url = sources.appendingPathComponent(name)
            return (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let client = try source("DoorClient/Exchange.swift")
        let library = try source("RelayKit/Transfer.swift")
        return (client, library)
    }

    private func expectRejected(_ result: Gate.Result, reason: String, file: String) {
        #expect(result.diagnostics.contains { $0.span.file == file && $0.message.hasPrefix(reason) }, "\(result.diagnostics)")
        #expect(!result.diagnostics.contains { $0.message.contains("Import a checked module") })
        #expect(result.bindings.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "Exchange" })
    }

    @Test func theAttachedHolderDefersItsProcessPlanUntilConcreteBinding() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/RenamedHolder/Sources/RelayKit/FIFO.swift")
        let file = try String(contentsOf: path, encoding: .utf8)
        let holder = try #require(Parser.parse(source: file).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.last)
        let attached = Gate.check(declaration: holder)
        #expect(attached.diagnostics.isEmpty)
        #expect(attached.model == nil)
        #expect(attached.resolvedOwner == nil)
        #expect(attached.sites.isEmpty)
        #expect(attached.effects == nil)
        #expect(attached.processes.allSatisfy { $0.plan == nil })

        let complete = Gate.check(source: file, file: path.path)
        #expect(complete.diagnostics.isEmpty, "\(complete.diagnostics)")
        let isolated = Gate.check(source: holder.trimmedDescription, file: path.path)
        #expect(isolated.diagnostics.contains { $0.message.contains("visible generic model") })
        let incorrect = file.replacingOccurrences(of: "FIFO<Request>", with: "FIFO<Request, Request>")
        try #require(incorrect != file)
        let wrongArity = Gate.check(source: incorrect, file: path.path)
        #expect(wrongArity.diagnostics.contains { $0.message.contains("visible generic model") })
    }

    @Test func forwardingBindsTheImportedTemplate() throws {
        let (client, library) = try forwardingSources()
        let result = Gate.check(sources: [client], libraries: ["RelayKit": [library]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.bindings.map(\.alias.name) == ["Exchange"])
        #expect(result.models.map(\.name.swift) == ["Chime", "Exchange"])
    }

    @Test func rejectedTemplateIsSilentWhenAnotherModuleSuppliesTheAlias() throws {
        let (client, library) = try forwardingSources()
        let invalid = library.source.replacingOccurrences(of: "step(request)", with: "step(true)")
        try #require(invalid != library.source)
        let qualified = client.source.replacingOccurrences(of: "import RelayKit", with: "import RelayKit\nimport OtherKit")
            .replacingOccurrences(of: "ExchangeOnce<Chime>", with: "RelayKit.ExchangeOnce<Chime>")
        let result = Gate.check(sources: [(client.file, qualified)],
            libraries: ["RelayKit": [library], "OtherKit": [("Other.swift", invalid)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.bindings.map(\.module) == ["RelayKit"])
        #expect(result.models.contains { $0.name.swift == "Exchange" })
    }

    @Test func anUnboundRequestStillChecksIndependentWritesInTheSuffix() throws {
        let (client, library) = try forwardingSources()
        let invalid = library.source.replacingOccurrences(of: "observedResults.append(reply)",
            with: "observedResults.append(reply)\n        observedResults = unknownFlag")
        try #require(invalid != library.source)
        let open = Gate.check(source: invalid, file: library.file)
        #expect(open.diagnostics.contains { $0.message.contains("unknownFlag") })
        #expect(open.templateRecords.isEmpty)
        #expect(open.models.isEmpty)
        #expect(open.memberRecords.isEmpty)
        let bound = Gate.check(sources: [client], libraries: ["RelayKit": [(library.file, invalid)]])
        expectRejected(bound, reason: "`unknownFlag` is not a property", file: library.file)
    }

    @Test func forwardingRejectsARequestOfTheWrongType() throws {
        let (client, library) = try forwardingSources()
        let invalid = library.source.replacingOccurrences(of: "step(request)", with: "step(true)")
        try #require(invalid != library.source)
        let result = Gate.check(sources: [client], libraries: ["RelayKit": [(library.file, invalid)]])
        expectRejected(result, reason: "Expected Chime.Input.", file: library.file)
    }

    @Test func forwardingRejectsAReceiverWithoutInputs() throws {
        let (client, library) = try forwardingSources()
        let clientSource = client.source.replacingOccurrences(of: "typealias Exchange = ExchangeOnce<Chime>", with: """
        @TLAModel
        struct Silent {
            private(set) var rang = false
            @Process private mutating func listen() async throws { try await record() }
            @Step private mutating func record() throws { rang = true }
        }
        typealias Exchange = ExchangeOnce<Silent>
        """)
        try #require(clientSource != client.source)
        let result = Gate.check(sources: [(client.file, clientSource)], libraries: ["RelayKit": [library]])
        expectRejected(result, reason: "The receiver has no public actions.", file: library.file)
    }

    @Test func specializedGuardsAreCheckedBeforeHolderWrites() throws {
        let (client, library) = try forwardingSources()
        let changed = library.source
            .replacingOccurrences(of: "@Process private", with: "private(set) var started = false\n    @Process private")
            .replacingOccurrences(of: "let reply = ", with: "started = true\n        let reply = ")
        try #require(changed.contains("started = true"))
        let result = Gate.check(sources: [client], libraries: ["RelayKit": [(library.file, changed)]])
        expectRejected(result, reason: "`try #when` comes before the first assignment", file: client.file)
    }

    @Test func storedDispatchValuesFollowTheReceiverShape() throws {
        let (client, library) = try forwardingSources()
        let renamed = library.source.replacingOccurrences(of: "ExchangeOnce", with: "Courier")
            .replacingOccurrences(of: "M:", with: "Receiver:")
            .replacingOccurrences(of: ": M\n", with: ": Receiver\n")
            .replacingOccurrences(of: "M.", with: "Receiver.")
        let source = client.source.replacingOccurrences(of: "ExchangeOnce", with: "Courier")
            .replacingOccurrences(of: "ring(loud: Bool)", with: "ring(loud: Swift.Bool)")
        let result = Gate.check(sources: [(client.file, source)], libraries: ["RelayKit": [(library.file, renamed)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.bindings.map(\.alias.name) == ["Exchange"])
    }

    @Test(arguments: [
        ("loud", "tag", "The request label 'tag' is reserved for the action case."),
        ("mute()", "defaultValue()", "The action 'defaultValue' conflicts"),
        ("mute()", "tlaValue()", "The action 'tlaValue' conflicts"),
        ("loud: Bool", "@In([[true]]) loud: [Bool]", "The request field 'loud'"),
        ("-> Bool", "-> [Bool]", "The reply of 'ring'"),
    ])
    func storedDispatchRequiresProjectableCases(before: String, after: String, reason: String) throws {
        let (client, library) = try forwardingSources()
        var invalid = client.source.replacingOccurrences(of: before, with: after)
        try #require(invalid != client.source)
        if after == "@In([[true]]) loud: [Bool]" {
            invalid = invalid.replacingOccurrences(of: "return loud", with: "return loud == [true]")
        }
        if after == "-> [Bool]" {
            invalid = invalid.replacingOccurrences(of: "return loud", with: "return [loud]")
                .replacingOccurrences(of: "return false", with: "return [false]")
        }
        let concrete = invalid.components(separatedBy: "typealias Exchange")[0]
        let standalone = Gate.check(sources: [(client.file, concrete)], libraries: ["RelayKit": [library]])
        try #require(standalone.diagnostics.isEmpty, "\(standalone.diagnostics)")
        let result = Gate.check(sources: [(client.file, invalid)], libraries: ["RelayKit": [library]])
        expectRejected(result, reason: reason, file: library.file)
    }
}
