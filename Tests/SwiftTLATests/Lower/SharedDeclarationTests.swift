import SharedTypeFixtures
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion

/// Shared value semantics through the target compiler and ordinary Swift imports.
struct SharedDeclarationTests {
    private static let phase = """
        @TLAShared public enum SharedPhase: String, CaseIterable, Sendable, FormalCollectionElement {
            case idle, busy = "Busy"
        }
        """
    private static let types = """
        \(phase)
        @TLAShared public struct SharedTicket: Sendable, Hashable, FormalCollectionElement {
            public let owner: SharedPhase
            public let count: Int
        }
        """

    private static func bindings(_ source: String, libraries: [String: String] = ["SharedTypeFixtures": types]) throws -> String {
        let checked = check(source, libraries: libraries)
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        return try MacroExpansionHost.importedMembers(checked.importedModels, module: "Client",
            libraries: checked.importedFiles, siblings: checked.siblingFiles)
    }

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

    @Test("Imported values use their declared Swift and formal identities")
    func importedValue() {
        #expect(SharedPhase.busy.rawValue == "Busy")
        #expect(SharedPhase.busy.tlaValue == .string("Busy"))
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
            "SharedTypeFixtures": Self.types, "Another": Self.phase
        ])
        #expect(shared == nested)
    }

    @Test func rejectsDistinctSharedTypesEvenWithIdenticalSource() throws {
        let result = Self.check(Self.queue(named: "Queue"), libraries: [
            "SharedTypeFixtures": Self.types, "Another": Self.phase
        ])
        #expect(result.models.isEmpty)
        let refusal = try #require(result.diagnostics.first { $0.message.contains("Ambiguous linked Swift type 'SharedPhase'") })
        #expect(refusal.line > 0 && refusal.column > 0)
        #expect(refusal.message.contains("SharedTypeFixtures.SharedPhase"))
        #expect(refusal.message.contains("Another.SharedPhase"))
    }

    @Test func repeatedImportIsUnambiguous() throws {
        let queue = Self.queue(named: "Queue")
        let repeated = "import SharedTypeFixtures\n" + queue
        #expect(try Self.export(queue) == Self.export(repeated))
        try #require(!Self.bindings(repeated).isEmpty)
    }

    @Test("Both models use the shared enum and record at top level without redeclaring them",
          arguments: ["FirstQueue", "SecondQueue"])
    func twoModelsShareOneType(name: String) throws {
        let swift = try Self.bindings(Self.queue(named: name))
        for shared in ["SharedPhase", "SharedTicket"] {
            try #require(swift.contains(shared))
            #expect(!swift.contains("\(name).\(shared)"))
            #expect(!swift.contains("\(name).`\(shared)`"))
        }
        #expect(!swift.contains("enum SharedPhase"))
        #expect(!swift.contains("struct SharedTicket"))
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

    @Test("A library result can be compared with a shared case without a type annotation", arguments: [false, true])
    func inferredResult(imported: Bool) throws {
        let support = """
            @TLAShared public enum LampSignal: String, CaseIterable, Hashable, Sendable {
                case on = "Lit", off = "Dark"
            }
            @TLALibrary public enum LampRules {
                public static func signal(_ active: Bool) -> LampSignal {
                    active ? LampSignal.on : LampSignal.off
                }
            }
            """
        let source = """
            @TLAModel struct SwitchPanel {
                private(set) var lit = false
                @Action mutating func toggle() {
                    let signal = LampRules.signal(!lit)
                    lit = signal == LampSignal.on
                }
                @Invariant var consistent: Bool { lit || LampRules.signal(lit) == LampSignal.off }
            }
            """
        let result = imported ? Self.check(source, libraries: ["Lighting": support])
            : Gate.check(sources: [("Lamp.swift", support), ("Panel.swift", source)])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let bindings = try MacroExpansionHost.importedMembers(result.importedModels, module: "Client",
            libraries: result.importedFiles, siblings: result.siblingFiles)
        #expect(bindings.contains("extension SwitchPanel"))
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains(#""Lit""#) && tla.contains(#""Dark""#))
    }

    @Test("a model that does not name a linked type compiles as if it were not linked")
    func unnamedLinkedTypeChangesNothing() throws {
        let source = """
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func tick() { count += 1 }
            }
            """
        #expect(try Self.export(source) == Self.export(source, libraries: [:]))
        #expect(try Self.bindings(source).isEmpty)
    }
}
