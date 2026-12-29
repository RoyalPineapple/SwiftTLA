import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct RenamedHolderExportTests {
    private let library = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        public struct Forwarder<M: Model> {
            @Owned public private(set) var receiver: M
            public private(set) var recorded = false
            @Process private mutating func record() async throws { try await mark() }
            @Step private mutating func mark() throws { recorded = true }
        }
        """

    private let local = """
        import SwiftTLA
        import SwiftTLAMacros
        import RelayKit

        @TLAModel
        struct Bell {
            private(set) var rang = false
            @Process private mutating func sound() async throws { try await ring() }
            @Step private mutating func ring() throws { rang = true }
        }
        """

    @Test func rejectExtensionsInAnImportedLibrary() {
        let sibling = """
            @TLAModel
            public struct Client {
                public struct Token: Sendable { public let id: Int }
                private(set) var chosen = 0
                @Action public mutating func select(@In(1...2) id: Int) { chosen = id }
            }
            """
        func client(_ addition: String) -> Gate.Result {
            Gate.check(sources: [("Client.swift", local + "\ntypealias Door = Forwarder<Bell>")],
                libraries: ["RelayKit": [("Forwarder.swift", library), ("Sibling.swift", sibling + "\n" + addition)]])
        }
        let checked = client("")
        #expect(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        #expect(checked.models.map(\.name.swift) == ["Bell", "Door"])
        for invalid in [
            "public extension Client.Token { init(_ id: Int) { self.init(id: 99) } }",
            "public extension Client { mutating func select(_ id: Int) { chosen = 99 } }",
            "public extension Client { mutating func select(id: Bool = false) { chosen = 99 } }",
            "public extension Int { func select() {} }",
            "public extension Client.Token { typealias Int = Bool }",
            "public extension Client { static func select() {} }",
            "public extension Client: Comparable {}",
            "public extension Client { static func + (x: Client, y: Client) -> Client { x } }",
            "public extension Unknown { init(_ n: Int) { self.init() } }",
            "public extension Client { func hidden() {} }"
        ] {
            let refused = client(invalid)
            #expect(!refused.diagnostics.isEmpty, "\(invalid)")
            #expect(refused.bindings.isEmpty)
        }
    }

    @Test func renamedImportedHolderIsSpecialized() throws {
        let result = Gate.check(sources: [("Client.swift", local + "\ntypealias Door = Forwarder<Bell>")],
            libraries: ["RelayKit": [("Forwarder.swift", library)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["Bell", "Door"])
        let door = try #require(result.models.last)
        #expect(door.processes.count == 2)
        let module = try door.exported()
        #expect(module.tla.contains("MODULE Door "))
        #expect(module.tla.contains("receiver_ring"))
        #expect(module.tla.contains("mark"))
        #expect(module.tla.contains("rang"))
        #expect(module.tla.contains("recorded"))
    }

    @Test func importedHolderRejectsAnUnresolvedMember() {
        let result = Gate.check(sources: [("Client.swift", local + "\ntypealias Door = Forwarder<Missing>")],
            libraries: ["RelayKit": [("Forwarder.swift", library)]])
        #expect(result.diagnostics.contains { $0.message.contains("concrete model") })
        #expect(!result.models.contains { $0.name.swift == "Door" })
    }

    @Test func qualificationSelectsTheImportedHolderWithItsOwnAndTheMembersChecks() throws {
        let relay = library.replacingOccurrences(of: "recorded = false", with: """
            recorded = false
                @Invariant var beforeMark: Bool { !recorded }
                @Eventually var eventuallyRecorded: Bool { recorded }
            """)
        let client = local.replacingOccurrences(of: "rang = false", with: """
            rang = false
                @Invariant var silent: Bool { !rang }
                @Eventually var eventuallyRang: Bool { rang }
            """) + "\nimport OtherKit\ntypealias Door = RelayKit.Forwarder<Bell>"
        let result = Gate.check(sources: [("Client.swift", client)],
            libraries: ["RelayKit": [("Forwarder.swift", relay)], "OtherKit": [("Other.swift", library)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let door = try #require(result.models.first { $0.name.swift == "Door" })
        #expect(Set(door.claims.map(\.name.swift)) == ["receiver.silent", "beforeMark"])
        #expect(Set(door.temporals.map(\.name.swift)) == ["receiver.eventuallyRang", "eventuallyRecorded"])
        let module = try door.exported()
        #expect(module.configuration.contains("receiver_silent"))
        #expect(module.configuration.contains("beforeMark"))
        #expect(module.configuration.contains("receiver_eventuallyRang"))
        #expect(module.configuration.contains("eventuallyRecorded"))
    }

    @Test func distinctConcreteBindingsRetainTheirOwnClaims() throws {
        let client = local + """

            @TLAModel struct Chime {
                private(set) var struck = false
                @Process private mutating func play() async throws { try await strike() }
                @Step private mutating func strike() throws { struck = true }
                @Invariant var quiet: Bool { !struck }
            }
            typealias Door = Forwarder<Bell>
            typealias Clock = Forwarder<Chime>
            """
        let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Forwarder.swift", library)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let clock = try #require(result.models.first { $0.name.swift == "Clock" })
        let door = try #require(result.models.first { $0.name.swift == "Door" })
        #expect(clock.claims.map(\.name.swift) == ["receiver.quiet"])
        #expect(door.claims.isEmpty)
        let clockModule = try clock.exported()
        #expect(clockModule.tla.contains("receiver_strike"))
        #expect(!clockModule.tla.contains("receiver_ring"))
    }

    @Test func eachAliasNeedsAnUnambiguousImportInItsOwnFile() {
        let libraries = ["RelayKit": [("Forwarder.swift", library)], "OtherKit": [("Other.swift", library)]]
        for client in ["typealias Door = Forwarder<Bell>", "import RelayKit\nimport OtherKit\ntypealias Door = Forwarder<Bell>"] {
            let result = Gate.check(sources: [("Client.swift", client), ("Bell.swift", local)], libraries: libraries)
            #expect(!result.diagnostics.isEmpty)
            #expect(!result.models.contains { $0.name.swift == "Door" })
        }
    }

    @Test func missingVisibilityAndUnboundArgumentsAreRefused() {
        let hidden = library.replacingOccurrences(of: "public struct", with: "struct")
        let alias = "import RelayKit\ntypealias Door = Forwarder<Bell>"
        let result = Gate.check(sources: [("Alias.swift", alias)], libraries: ["RelayKit": [("Forwarder.swift", hidden)]])
        #expect(!result.diagnostics.isEmpty)
        for arguments in ["<Bell, Bell>", "", "<Bell<Int>>", "<Unknown>"] {
            let client = local + "\ntypealias Door = Forwarder" + arguments
            let check = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Forwarder.swift", library)]])
            #expect(!check.diagnostics.isEmpty)
            #expect(!check.models.contains { $0.name.swift == "Door" })
        }
    }

    @Test func privateBindingsAreRefusedBeforeGeneratingAnInaccessibleExtension() {
        let hidden = local.replacingOccurrences(of: "struct Bell", with: "private struct Bell")
        let libraries = ["RelayKit": [("Forwarder.swift", library)]]
        for (client, alias) in [
            (hidden, "typealias Door = Forwarder<Bell>"),
            (local, "private typealias Door = Forwarder<Bell>"),
            (local, "fileprivate typealias Door = Forwarder<Bell>"),
        ] {
            let result = Gate.check(sources: [("Bell.swift", client + "\n" + alias)], libraries: libraries)
            #expect(!result.diagnostics.isEmpty)
            #expect(result.bindings.isEmpty)
            #expect(!result.models.contains { $0.name.swift == "Door" })
        }
        let otherFile = Gate.check(sources: [("Bell.swift", hidden),
            ("Alias.swift", "import RelayKit\ntypealias Door = Forwarder<Bell>")], libraries: libraries)
        #expect(otherFile.diagnostics.contains { $0.message.contains("concrete model") })
    }

    @Test func twoAliasesForOneSwiftTypeCannotGenerateCompetingReceipts() {
        let client = local + """

            typealias Door = Forwarder<Bell>
            typealias Front = RelayKit.Forwarder<Bell>
            """
        let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Forwarder.swift", library)]])
        #expect(result.diagnostics.contains { $0.message.contains("already exports") })
        #expect(!result.models.contains { $0.name.swift == "Front" })
    }

    @Test func staleRecordNamesTheOriginalConcreteTypeAndChecksTheLiveAlias() throws {
        let result = Gate.check(sources: [("Client.swift", local + "\ntypealias Door = Forwarder<Bell>")],
            libraries: ["RelayKit": [("Forwarder.swift", library)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let binding = try #require(result.bindings.first)
        let source = binding.source(in: "DoorClient")
        #expect(source.contains("extension RelayKit.Forwarder where M == Bell"))
        #expect(source.contains("Swift.ObjectIdentifier(Self.self) == Swift.ObjectIdentifier(Door.self)"))
        #expect(source.contains("Bell._swiftTLAGateRecorded"))
        #expect(source.contains("Bell._swiftTLADeclaration?.digest"))
        #expect(source.contains(binding.alias.key))
        #expect(!source.contains("extension Door {"))
    }

    @Test func aRejectedReceiverCannotSupplyAConcreteBinding() {
        let rejected = local.replacingOccurrences(of: "rang = true", with: "rang = true; try #when(!rang)")
        let result = Gate.check(sources: [("Bell.swift", rejected),
            ("Alias.swift", "import RelayKit\ntypealias Door = Forwarder<Bell>")],
            libraries: ["RelayKit": [("Forwarder.swift", library)]])
        #expect(result.diagnostics.contains { $0.span.file == "Bell.swift" && $0.message.contains("before the first assignment") })
        #expect(result.diagnostics.contains { $0.span.file == "Alias.swift" && $0.message.contains("concrete model") })
        #expect(result.bindings.isEmpty)
    }

    @Test func templateBodyIsReadWithoutPublishingAnOpenModel() {
        let open = Gate.check(source: library, file: "Relay.swift")
        #expect(open.diagnostics.isEmpty)
        #expect(open.models.isEmpty)
        #expect(open.templateRecords.map(\.name) == ["Forwarder"])
        #expect(open.memberRecords.isEmpty)
        let invalid = library.replacingOccurrences(of: "recorded = true", with: "recorded = unknownFlag")
        let rejected = Gate.check(source: invalid, file: "Relay.swift")
        #expect(!rejected.diagnostics.isEmpty)
        #expect(rejected.templateRecords.isEmpty)
    }

    @Test func keyModelsStillRetainTheirDeclaredSymmetry() throws {
        let result = Gate.check(source: """
            @TLAModel struct Visits<ID: TLAKey> {
                let allowed: Set<ID>
                private(set) var seen: Set<ID> = []
                @Action mutating func visit(@In(\\Self.allowed) key: ID) { seen.insert(key) }
            }
            """, file: "Visits.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let visits = try #require(result.models.first)
        #expect(visits.keyParameters == ["ID"])
        #expect(result.templateRecords.isEmpty)
    }

    @Test func serviceAndOutputModelsNeedTypedHandlingAtTheBinding() throws {
        for field in [
            """
            protocol Log: Sendable { func note() }
                @Service var log: any Log
            """,
            "@Outputs enum Tone: Hashable, Sendable { case chime }",
        ] {
            let client = local.replacingOccurrences(of: "struct Bell {", with: "struct Bell {\n    " + field)
            let standalone = Gate.check(sources: [("Bell.swift", client)], libraries: ["RelayKit": [("Forwarder.swift", library)]])
            try #require(standalone.diagnostics.isEmpty, "\(standalone.diagnostics)")
            let result = Gate.check(sources: [("Client.swift", client + "\ntypealias Door = Forwarder<Bell>")],
                libraries: ["RelayKit": [("Forwarder.swift", library)]])
            #expect(result.diagnostics.contains { $0.message.contains("@Outputs or @Service") })
            #expect(!result.models.contains { $0.name.swift == "Door" })
        }
    }

    @Test func standaloneTemplatesRejectSendableOperationsBeforeBinding() {
        let template = """
            @TLAModel struct Pocket<Value: Sendable> {
                private(set) var slot: [Value] = []
                @Action mutating func set(_ value: Value) { if value == value { slot = [value] } }
            }
            """
        let result = Gate.check(source: template, file: "Pocket.swift")
        #expect(result.diagnostics.contains { $0.message.contains("Sendable payload") })
        #expect(result.templateRecords.isEmpty)
    }

    private let inbox = """
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel public struct SendableInbox<Payload: Sendable> {
            public private(set) var pending: [Payload] = []
            @Action public mutating func put(_ payload: Payload) throws(Refusal) {
                try #when(pending.count < 2, "full")
                pending.append(payload)
            }
            @Action public mutating func pop() throws(Refusal) {
                try #when(!pending.isEmpty, "empty")
                pending = Array(pending.dropFirst())
            }
            @Invariant var bounded: Bool { pending.count <= 2 }
        }
        """

    @Test func finitePayloadReceiptUsesTheCheckedAliasBesideOrdinarySiblingModels() throws {
        let sibling = """
            import SwiftTLA
            import SwiftTLAMacros
            @TLAModel public struct Counter {
                public private(set) var incremented = false
                @Action public mutating func bump() { incremented = true }
            }
            @TLAModel struct PrivateHelper {
                private(set) var active = true
                @Action mutating func finish() { active = false }
            }
            """
        let sources = [("Inbox.swift", inbox), ("Counter.swift", sibling)]
        let client = "import RelayKit\ntypealias Inbox = RelayKit.SendableInbox<Bool>"
        let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": sources])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["Inbox"])
        let concrete = try #require(result.models.first)
        #expect(concrete.claims.map(\.name.swift) == ["bounded"])
        let module = try concrete.exported()
        #expect(module.tla.contains("MODULE Inbox "))
        #expect(module.tla.contains("BOOLEAN"))
        #expect(module.configuration.contains("bounded"))
        let binding = try #require(result.bindings.first)
        #expect(binding.receivers.isEmpty)
        let record = binding.source(in: "DoorClient")
        #expect(record.contains("extension RelayKit.SendableInbox where Payload == Swift.Bool"))
        #expect(record.contains("Swift.ObjectIdentifier(Self.self) == Swift.ObjectIdentifier(Inbox.self)"))
        #expect(record.contains(binding.alias.key))
        #expect(record.contains(binding.template.digest))
        #expect(!record.contains("extension Inbox"))
        #expect(!record.contains("&& \n"))
    }

    @Test func valueAliasesCannotDuplicateAReceiptByQualifyingBool() {
        let client = """
            import RelayKit
            typealias Inbox = SendableInbox<Bool>
            typealias Other = RelayKit.SendableInbox<Swift.Bool>
            """
        let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Posts.swift", inbox)]])
        #expect(result.diagnostics.contains { $0.message.contains("already exports") })
        #expect(!result.models.contains { $0.name.swift == "Other" })
    }

    private let sameNamedSibling = """
            import SwiftTLA
            import SwiftTLAMacros
            @TLAModel public struct Bell {
                public private(set) var pulsed = false
                @Action public mutating func pulse() { pulsed = true }
            }
            """

    @Test func importedOrdinaryModelCannotBeReboundToASameNamedClientDeclaration() {
        let dependencies = ["RelayKit": [("Forwarder.swift", library), ("LibraryBell.swift", sameNamedSibling)]]
        let client = local + "\ntypealias Door = Forwarder<Bell>"
        let result = Gate.check(sources: [("Client.swift", client)], libraries: dependencies)
        #expect(result.diagnostics.contains { $0.message.contains("also a model in 'RelayKit'") })
        #expect(result.bindings.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "Door" })
    }

    @Test func anUnresolvedLibraryMemberCannotFallBackToAClientModel() throws {
        let field = "var pending: [Payload] = []"
        let open = inbox.replacingOccurrences(of: field,
            with: "\(field)\n    @Owned public private(set) var localBell = Bell()")
        try #require(open.contains("@Owned public private(set) var localBell = Bell()"))
        let client = local + "\ntypealias Inbox = SendableInbox<Bool>"
        let result = Gate.check(sources: [("Client.swift", client)],
            libraries: ["RelayKit": [("Inbox.swift", open), ("LibraryBell.swift", sameNamedSibling)]])
        #expect(!result.diagnostics.isEmpty)
        #expect(result.bindings.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "Inbox" })
    }

    @Test func holderSuppliesTheIntegerAliasDomain() throws {
        let client = """
            import RelayKit
            typealias Inbox = SendableInbox<Int>
            @TLAModel struct Author {
                @Owned private(set) var slot = Inbox()
                @Action mutating func submit() throws(Refusal) {
                    try slot.put(7)
                }
            }
            """
        let accepted = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Posts.swift", inbox)]])
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let role = try #require(accepted.models.first { $0.name.swift == "Inbox" })
        #expect(role.checkedOnlyInHolder)
        let root = try #require(accepted.models.first { $0.name.swift == "Author" })
        #expect(!root.checkedOnlyInHolder)
        #expect(try root.exported().tla.contains("submit"))
    }

    @Test func aHolderCannotHideAnUnmarkedConcreteRootParameter() {
        let template = inbox.replacingOccurrences(of: "func put(_ payload: Payload)",
            with: "func put(_ payload: Payload, key: Int)")
        let client = """
            import RelayKit
            typealias Inbox = SendableInbox<Bool>
            @TLAModel struct Author {
                @Owned private(set) var slot = Inbox()
                @Action mutating func submit() throws(Refusal) {
                    try slot.put(true, key: 7)
                }
            }
            """
        let rejected = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Posts.swift", template)]])
        #expect(rejected.diagnostics.contains { $0.message.contains("finite external inputs") })
        #expect(rejected.bindings.isEmpty)
    }

    @Test func payloadsRequireAccessibleAliasesAndAFiniteExternalDomain() {
        for alias in [
            "private typealias Inbox = SendableInbox<Bool>",
            "fileprivate typealias Inbox = SendableInbox<Bool>",
            "typealias Inbox = SendableInbox<Int>",
            "typealias Inbox = SendableInbox<Unknown>",
        ] {
            let client = "import RelayKit\n" + alias
            let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Posts.swift", inbox)]])
            #expect(!result.diagnostics.isEmpty, "\(alias)")
            #expect(result.bindings.isEmpty)
            #expect(result.models.isEmpty)
        }
    }

    @Test func storingBoolCannotGrantEqualityToTheOpenTemplate() {
        let invalid = inbox.replacingOccurrences(of: "pending.append(payload)",
            with: "if payload == payload { pending.append(payload) }")
        let result = Gate.check(sources: [("Client.swift", "import RelayKit\ntypealias Inbox = SendableInbox<Bool>")],
            libraries: ["RelayKit": [("Posts.swift", invalid)]])
        #expect(!result.diagnostics.isEmpty)
        #expect(result.models.isEmpty)
        #expect(result.bindings.isEmpty)
    }

    @Test(arguments: [
        "let next = payload; if next == payload { pending.append(next) }",
        "if pending == pending { pending.append(payload) }",
        "let entries = [payload]; if entries == [payload] { pending.append(payload) }",
    ])
    func opaqueUsesStayInvalidWhenBoundToBool(_ body: String) throws {
        let source = inbox.replacingOccurrences(of: "pending.append(payload)", with: body)
        let standalone = Gate.check(source: source, file: "Posts.swift")
        #expect(standalone.diagnostics.contains { $0.message.contains("Sendable payload") })
        #expect(standalone.templateRecords.isEmpty)
        let client = "import RelayKit\ntypealias Inbox = SendableInbox<Bool>"
        let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Posts.swift", source)]])
        #expect(!result.diagnostics.isEmpty)
        #expect(result.models.isEmpty)
        #expect(result.bindings.isEmpty)
    }

    @Test func payloadContainerCountsCanStillBeCompared() throws {
        let source = inbox.replacingOccurrences(of: "pending.append(payload)",
            with: "if pending.count == 0 { pending.append(payload) }")
        let standalone = Gate.check(source: source, file: "Posts.swift")
        try #require(standalone.diagnostics.isEmpty, "\(standalone.diagnostics)")
        #expect(standalone.templateRecords.count == 1)
        let client = "import RelayKit\ntypealias Inbox = SendableInbox<Bool>"
        let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Posts.swift", source)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.bindings.count == 1)
    }

    @Test func payloadBoundAtImportHasTheConcreteDomain() throws {
        let template = """
            import SwiftTLA
            import SwiftTLAMacros
            @TLAModel public struct Pocket<Value: Sendable> {
                public private(set) var slot: [Value] = []
                @Action public mutating func set(_ value: Value) { slot = [value] }
            }
            """
        let client = "import RelayKit\ntypealias Flags = Pocket<Bool>"
        let result = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("Pocket.swift", template)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let flags = try #require(result.models.first)
        #expect(flags.name.swift == "Flags")
        let module = try flags.exported()
        #expect(module.tla.contains("MODULE Flags "))
        #expect(module.tla.contains("BOOLEAN"))
    }
}
