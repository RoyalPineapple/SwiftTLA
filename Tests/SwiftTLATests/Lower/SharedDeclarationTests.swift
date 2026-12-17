import SharedTypeFixtures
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

    private enum LinkedReading: TLALinked {
        static var tlaSwiftName: String { "SharedReading" }
        static var tlaLinkage: TLALinkage {
            .source("enum SharedReading: Hashable, Sendable { case none; case level(amount: Int, limit: Int) }")
        }
    }

    /// A model that names the shared types. `types` declares them nested instead, for the comparison below.
    private static func queue(named name: String, types: String = "") -> String {
        """
        @TLAModel
        enum \(name) {
            \(types)
            struct State {
                var phase: SharedPhase = SharedPhase.idle
                var tickets: FormalSet<SharedTicket>
            }
            enum Action: String, CaseIterable, Sendable { case start, stop }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
                    let state = State.initially(in: scope, tickets: .value(FormalSet<SharedTicket>()))
                    Do(Action.start) {
                        Guard(state.phase == SharedPhase.idle)
                        state.phase.set(SharedPhase.busy)
                        state.tickets.insert(SharedTicket.expression(owner: SharedPhase.busy, count: 1))
                    }
                    Do(Action.stop) {
                        Guard(state.phase == SharedPhase.busy)
                        state.phase.set(SharedPhase.idle)
                    }
                }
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
        let tla = try CompiledModel(fixtureSource: Self.queue(named: "SharedQueue"), declarationNamed: "SharedQueue",
            linked: Self.linked).render().tlaBundle.tla
        // Hand-written expectation: the enum is its raw strings, the record a TLA+ record of its two fields.
        #expect(tla.contains(#"phase = "idle""#))
        let start = try #require(tla.split(whereSeparator: \.isNewline).first { $0.hasPrefix("start == ") })
        let busyBindings = start.matches(of: #/\bLET ([A-Za-z_][A-Za-z_0-9]*) == "Busy" IN\b/#)
        let phaseWrites = start.matches(of: #/\bphase' = ([A-Za-z_][A-Za-z_0-9]*)(?=\s*(?:\)|/\\|$))/#)
        try #require(busyBindings.count == 1)
        try #require(phaseWrites.count == 1)
        let binding = busyBindings[0]
        let write = phaseWrites[0]
        #expect(write.1 == binding.1)
        #expect(binding.range.upperBound <= write.range.lowerBound)
        #expect(start.contains(#"[owner |-> "Busy", count |-> 1]"#))
    }

    @Test("a shared type exports the formal values of the same declaration nested in the model")
    func sharedMatchesNested() throws {
        let shared = try CompiledModel(fixtureSource: Self.queue(named: "Queue"), declarationNamed: "Queue",
            linked: Self.linked).render().tlaBundle.tla
        let nested = try CompiledModel(fixtureSource: Self.queue(named: "Queue", types: Self.nestedTypes),
            declarationNamed: "Queue", linked: Self.linked + [AnotherPhase.self]).render().tlaBundle.tla
        #expect(shared == nested)
    }

    @Test func rejectsDistinctSharedTypesEvenWithIdenticalSource() throws {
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
        #expect(try once.render().tlaBundle.tla == twice.render().tlaBundle.tla)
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
                var reading: SharedReading = SharedReading.none

                static func limit(_ value: SharedReading) -> Int {
                    switch value {
                    case .none: 0
                    case .level(_, let bound): bound
                    }
                }

                @Action("measure") mutating func measure() throws {
                    try require(Self.limit(reading) == 0)
                    reading = SharedReading.level(amount: 1, limit: 3)
                }
            }
            """
        let tla = try CompiledModel(fixtureSource: source, declarationNamed: name, linked: Self.linked + [LinkedReading.self])
            .render().tlaBundle.root.tla
        // Hand-written expectation: each case is a record tagged with its name, and the switch reads that tag.
        #expect(tla.contains(#"reading = [tag |-> "none"]"#), "\(tla)")
        #expect(tla.contains(#"[tag |-> "level", amount |-> 1, limit |-> 3]"#), "\(tla)")
        let (limit, value) = try RecursiveDataContractTests.definition(of: "limit", in: tla)
        #expect(limit.contains("(CASE (\(value)).tag = \"none\" -> 0 [] (\(value)).tag = \"level\" -> "
            + "(LET bound == (\(value)).limit IN bound))"), "\(tla)")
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
                struct State { var count = 0 }
                enum Step: String, CaseIterable, Sendable { case tick }
                static var spec: TLASpec {
                    #spec(State.self, actions: Step.self) { state in
                        Do(Step.tick) { state.count.set(state.count + 1) }
                    }
                }
            }
            """
        let linked = try CompiledModel(fixtureSource: source, declarationNamed: "Counter", linked: Self.linked)
        let standard = try CompiledModel(fixtureSource: source, declarationNamed: "Counter")
        #expect(try linked.render().tlaBundle.tla == standard.render().tlaBundle.tla)
        #expect(try linked.nativeMembers().map(\.description) == standard.nativeMembers().map(\.description))
    }

    @Test("a local value named like a linked type does not link the type")
    func localValueNamedLikeLinkedType() throws {
        // As in the Echo port, whose `Node` is a set of nodes, while the ports' plugin links the German `Node` enum.
        let source = """
            @TLAModel struct BoundedCounter {
                struct State { var count = 0 }
                enum Step: String, CaseIterable, Sendable { case tick }
                static var spec: TLASpec {
                    #spec(State.self, actions: Step.self) { state in
                        let SharedPhase = IntRange(0, through: 2)
                        Do(Step.tick) {
                            Guard(SharedPhase.contains(state.count + 1))
                            state.count.set(state.count + 1)
                        }
                    }
                }
            }
            """
        let linked = try CompiledModel(fixtureSource: source, declarationNamed: "BoundedCounter", linked: Self.linked)
        let standard = try CompiledModel(fixtureSource: source, declarationNamed: "BoundedCounter")
        #expect(try linked.render().tlaBundle.tla == standard.render().tlaBundle.tla)
        #expect(try linked.nativeMembers().map(\.description) == standard.nativeMembers().map(\.description))
    }
}
