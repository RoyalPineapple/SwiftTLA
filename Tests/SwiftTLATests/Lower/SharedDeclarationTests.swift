import SharedTypeFixtures
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A struct or enum declared once with `@TLAShared` in another module, and named by models whose plugin links it.
struct SharedDeclarationTests {
    private static let linked: [any TLALinked.Type] = TLAStandardLibrary.linked + [SharedPhase.self, SharedTicket.self]

    private enum AnotherPhase: TLALinked {
        static var tlaSwiftName: String { "SharedPhase" }
        static var tlaLinkage: TLALinkage { .source(SharedPhase._tlaSource) }
    }

    private static let types = """
        @TLAShared \(SharedPhase._tlaSource)
        @TLAShared \(SharedTicket._tlaSource)
        """

    private static func check(_ source: String, libraries: [String: String] = ["SharedTypeFixtures": types]) -> Gate.Result {
        let imports = libraries.keys.sorted().map { "import " + $0 }
        let files = Dictionary(uniqueKeysWithValues: libraries.map { ($0.key, [(file: $0.key + ".swift", source: $0.value)]) })
        return Gate.check(sources: [("Model.swift", (imports + [source]).joined(separator: "\n"))], libraries: files)
    }

    private static func export(_ source: String, libraries: [String: String] = ["SharedTypeFixtures": types]) throws -> String {
        let result = check(source, libraries: libraries)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported().tla
    }

    /// A model that names the shared types. `types` declares them nested instead, for the comparison below.
    private static func queue(named name: String, types: String = "") -> String {
        """
        @TLAModel
        struct \(name) {
            \(types)
            private(set) var phase: SharedPhase = SharedPhase.idle
            private(set) var tickets: Set<SharedTicket> = []

            @Action mutating func start() throws {
                try #when(phase == SharedPhase.idle)
                phase = SharedPhase.busy
                tickets.insert(SharedTicket(owner: SharedPhase.busy, count: 1))
            }

            @Action mutating func stop() throws {
                try #when(phase == SharedPhase.busy)
                phase = SharedPhase.idle
            }
        }
        """
    }

    private static let nestedTypes = """
        enum SharedPhase: String, CaseIterable, Sendable, FormalCollectionElement {
            case idle, busy = "Busy"
        }
        struct SharedTicket: Sendable, Hashable, FormalCollectionElement {
            let owner: SharedPhase
            let count: Int
        }
        """

    @Test("a shared enum and record carry their declaration without attributes, access or trivia")
    func carriesDeclarationSource() {
        // Hand-written: the declarations above as the plugin reads them.
        #expect(SharedPhase._tlaSource == """
            enum SharedPhase: String, CaseIterable, Sendable, FormalCollectionElement {
                case idle, busy = "Busy"
            }
            """)
        #expect(SharedTicket._tlaSource == """
            struct SharedTicket: Sendable, Hashable, FormalCollectionElement {
                public let owner: SharedPhase
                public let count: Int
            }
            """)
        #expect(SharedPhase.tlaSwiftName == "SharedPhase")
        #expect(SharedTicket.tlaSwiftName == "SharedTicket")
    }

    @Test("a model exports a shared enum's raw values and a shared record's fields")
    func exportsSharedFormalValues() throws {
        let tla = try Self.export(Self.queue(named: "SharedQueue"))
        #expect(tla.contains(#"phase = "idle""#))
        #expect(tla.contains(#"""
            start ==
                /\ phase = "idle"
                /\ phase' = "Busy"
                /\ tickets' = tickets \union {[owner |-> "Busy", count |-> 1]}
            """#))
    }

    @Test("a shared type exports the formal values of the same declaration nested in the model")
    func sharedMatchesNested() throws {
        let shared = try Self.export(Self.queue(named: "Queue"))
        let nested = try Self.export(Self.queue(named: "Queue", types: Self.nestedTypes), libraries: [
            "SharedTypeFixtures": Self.types, "Another": "@TLAShared \(SharedPhase._tlaSource)"
        ])
        #expect(shared == nested)
    }

    @Test func rejectsDistinctSharedTypesEvenWithIdenticalSource() throws {
        let result = Self.check(Self.queue(named: "Queue"), libraries: [
            "SharedTypeFixtures": Self.types, "Another": "@TLAShared \(SharedPhase._tlaSource)"
        ])
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("SharedPhase") })
        do {
            _ = try CompiledModel(fixtureSource: Self.queue(named: "Queue"), declarationNamed: "Queue",
                linked: Self.linked + [AnotherPhase.self])
            Issue.record("Expected an ambiguity for the two linked declarations of SharedPhase")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == "Ambiguous linked Swift type 'SharedPhase'.")
            #expect(diagnostic.source == "SharedPhase")
            #expect(diagnostic.sourceSpan.location != .unavailable)
            #expect(diagnostic.actual.contains("SharedTypeFixtures.SharedPhase"))
            #expect(diagnostic.actual.contains("AnotherPhase"))
        }
    }

    @Test func repeatedLinkOfOneSharedTypeIsUnambiguous() throws {
        let queue = Self.queue(named: "Queue")
        let once = try CompiledModel(fixtureSource: queue, declarationNamed: "Queue", linked: Self.linked)
        let twice = try CompiledModel(fixtureSource: queue, declarationNamed: "Queue", linked: Self.linked + [SharedPhase.self])
        #expect(try once.nativeMembers().map(\.description) == twice.nativeMembers().map(\.description))
        #expect(try Self.export(queue) == Self.export("import SharedTypeFixtures\n" + queue))
    }

    @Test("two models in different modules name one shared type")
    func twoModelsShareOneType() throws {
        let first = try CompiledModel(fixtureSource: Self.queue(named: "FirstQueue"), declarationNamed: "FirstQueue",
            linked: Self.linked)
        let second = try CompiledModel(fixtureSource: Self.queue(named: "SecondQueue"), declarationNamed: "SecondQueue",
            linked: Self.linked)
        for model in [first, second] {
            let swift = try model.nativeMembers().map(\.description).joined(separator: "\n")
            #expect(swift.contains("SharedPhase"))
            #expect(!swift.contains("enum SharedPhase"))
            #expect(!swift.contains("struct SharedTicket"))
        }
    }

    @Test("two models build and switch over one shared enum with payloads by its declared cases", arguments: ["FirstGauge", "SecondGauge"])
    func modelsShareEnumWithPayloads(name: String) throws {
        let source = """
            @TLAModel struct \(name) {
                private(set) var reading: SharedReading = SharedReading.none

                static func limit(_ value: SharedReading) -> Int {
                    switch value {
                    case .none: 0
                    case .level(_, let bound): bound
                    }
                }

                @Action mutating func measure() throws {
                    try #when(Self.limit(reading) == 0)
                    reading = SharedReading.level(amount: 1, limit: 3)
                }
            }
            """
        let reading = "@TLAShared enum SharedReading: Hashable, Sendable { case none; case level(amount: Int, limit: Int) }"
        let tla = try Self.export(source, libraries: ["Gauges": reading])
        // Hand-written expectation: each case is a record tagged with its name, and the switch reads that tag.
        #expect(tla.contains(#"reading = [tag |-> "none"]"#), "\(tla)")
        #expect(tla.contains(#"[tag |-> "level", amount |-> 1, limit |-> 3]"#), "\(tla)")
        let (limit, value) = try RecursiveDataContractTests.definition(of: "limit", in: tla)
        #expect(limit.contains("IF \(value).tag = \"none\" THEN 0 ELSE LET bound == \(value).limit IN bound"), "\(tla)")
    }

    @Test("generated Swift names a shared type at top level, not as a member of the model")
    func namesSharedTypeAtTopLevel() throws {
        let swift = try CompiledModel(fixtureSource: Self.queue(named: "TopLevelQueue"), declarationNamed: "TopLevelQueue",
            linked: Self.linked).nativeMembers().map(\.description).joined(separator: "\n")
        #expect(!swift.contains("TopLevelQueue.`SharedPhase`"))
        #expect(!swift.contains("TopLevelQueue.SharedPhase"))
        #expect(!swift.contains("TopLevelQueue.`SharedTicket`"))
        #expect(!swift.contains("TopLevelQueue.SharedTicket"))
    }

    @Test("a model that does not name a linked type compiles as if it were not linked")
    func unnamedLinkedTypeChangesNothing() throws {
        let source = """
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func tick() { count += 1 }
            }
            """
        let linked = try CompiledModel(fixtureSource: source, declarationNamed: "Counter", linked: Self.linked)
        let standard = try CompiledModel(fixtureSource: source, declarationNamed: "Counter")
        #expect(try Self.export(source) == Self.export(source, libraries: [:]))
        #expect(try linked.nativeMembers().map(\.description) == standard.nativeMembers().map(\.description))
    }

    @Test("a local value named like a linked type does not link the type")
    func localValueNamedLikeLinkedType() throws {
        // As in the Echo port, whose `Node` is a set of nodes, while the ports' plugin links the German `Node` enum.
        let source = """
            @TLAModel struct BoundedCounter {
                private(set) var count = 0
                @Action mutating func tick() throws {
                    let SharedPhase = 0...2
                    try #when(SharedPhase.contains(count + 1))
                    count += 1
                }
            }
            """
        let linked = try CompiledModel(fixtureSource: source, declarationNamed: "BoundedCounter", linked: Self.linked)
        let standard = try CompiledModel(fixtureSource: source, declarationNamed: "BoundedCounter")
        #expect(try Self.export(source) == Self.export(source, libraries: [:]))
        #expect(try linked.nativeMembers().map(\.description) == standard.nativeMembers().map(\.description))
    }
}
