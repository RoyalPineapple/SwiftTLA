import SplitGenCore
import Testing

/// The harness (DESIGN.md, "Pieces of one wall", 3) and the holder's copy (2), on small models.
@Suite struct HarnessAndHolderTests {
    static let item = """
        enum Item: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
            case tea, cake
        }
        """

    /// R5: the real member, linked with the wall's capacity; each action is a send into its inbox. R8: an action
    /// without parameters needs no message type. R9: `afterRefusal`. The handler takes what the holder takes.
    @Test func theHarnessLinksTheRealMemberAndSendsEachAction() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case placed(item: Item)
                case noise
            }

            private(set) var busy = false

            @Action mutating func place(_ item: Item, @In(1...3) count: Int, for table: Bool) throws {
                try #when(!busy, "busy")
                outputs.placed(item: item)
            }

            @Action mutating func ping() {
                outputs.noise()
            }
        """, holderExtra: """
            @Outputs(of: \\Self.$m)
            private mutating func mSaid(_ output: M.Output) {
                switch output {
                case .placed(let item): seen = item
                case .noise: break
                }
            }

            private(set) var seen: Item = .tea

            @Action mutating func go(_ item: Item) throws {
                try $m.send(.place(item, count: 1, for: true))
            }
        """, more: Self.item)
        let harness = piece(outcome, "MHarness.swift")
        expectStruct(harness, "MHarness", """
            @TLAModel
            struct MHarness {
                @Linked(capacity: 2) var m = M()
                private(set) var takingOutputs = false

                @Action mutating func sendPlace(item: Item, @In(1...3) count: Int, table: Bool) throws {
                    try $m.send(.place(item, count: count, for: table))
                }

                @Action mutating func sendPing() throws {
                    try $m.send(.ping)
                }

                @Action mutating func afterRefusal() throws {
                    try #when(true)
                }

                @Action mutating func switchTaking() {
                    takingOutputs = !takingOutputs
                }

                @Outputs(of: \\Self.$m)
                private mutating func mSaid(_ output: M.Output) throws {
                    switch output {
                    case .placed: try #when(takingOutputs)
                    case .noise: break
                    }
                }
            }
            """)
        #expect(harness.contains("// split-gen: batch 1 because Holder sends at most 1 message to m in one step"))
        #expect(harness.contains("// split-gen: outputs handled placed; dropped noise, as Holder's handler does"))
    }

    /// R6: the holder's owned member sends up to two messages in one step, and each output it says makes the holder's
    /// handler send one more: the bound is 4 (an upper bound: a branch counts its larger side for sends and for
    /// outputs separately; the real most is 3), and the environment sends batches of up to two (the inbox holds two).
    @Test func theEnvironmentSendsBatchesAsLargeAsTheHolders() {
        let outcome = split("""
            @Action mutating func ping() {
            }

            @Action mutating func pong(_ loud: Bool) {
            }
        """, holderExtra: """
            @Owned private(set) var front = Front(m: \\Self.$m)

            @Action mutating func go(_ twice: Bool) throws {
                try front.go(twice)
            }

            @Outputs(of: \\Self.front)
            private mutating func frontSaid(_ output: Front.Output) throws {
                switch output {
                case .sent: try $m.send(.pong(true))
                }
            }
        """, more: """
            @TLAModel
            struct Front {
                @Outputs
                enum Output: Hashable, Sendable {
                    case sent
                }

                @Linked var m: M

                @Action mutating func go(_ twice: Bool) throws {
                    try $m.send(.ping)
                    if twice {
                        try $m.send(.ping)
                    } else {
                        outputs.sent()
                    }
                    outputs.sent()
                }
            }
            """)
        let harness = piece(outcome, "MHarness.swift")
        #expect(harness.contains("// split-gen: batch 2 because Holder sends at most 4 messages to m in one step"), "\(harness)")
        #expect(harness.contains("@Action mutating func sendPingThenPong(_ loud2: Bool) throws") == false)
        #expect(harness.contains("@Action mutating func sendPingThenPong(loud2: Bool) throws {"))
        #expect(harness.contains("        try $m.send(.ping)\n        try $m.send(.pong(loud2))"))
        #expect(harness.contains("@Action mutating func sendPongThenPong(loud1: Bool, loud2: Bool) throws {"))
        #expect(!harness.contains("ThenPingThen"))
    }

    @Test func aSendInALoopOfTheHolderRefusesTheWall() {
        let outcome = split("""
            @Action mutating func ping() {
            }
        """, holderExtra: """
            @Action mutating func go(@In(1...2) times: Int) throws {
                for _ in 0..<times {
                    try $m.send(.ping)
                }
            }
        """)
        guard case .refused(let refusal)? = outcome else {
            Issue.record("expected a refusal, got \(String(describing: outcome))")
            return
        }
        #expect(refusal.message.contains("cannot bound how many messages `Holder.go` sends to `m`"))
    }

    @Test func anotherLinkedMemberGivenTheWallsRoleRefusesTheWall() {
        let outcome = split("""
            @Action mutating func ping() {
            }
        """, holderExtra: """
            @Linked var other = Other(m: \\Self.$m)
        """, more: """
            @TLAModel
            struct Other {
                @Linked var m: M
            }
            """)
        guard case .refused(let refusal)? = outcome else {
            Issue.record("expected a refusal, got \(String(describing: outcome))")
            return
        }
        #expect(refusal.message.contains("two senders into one inbox"))
    }

    @Test func theHolderAndEveryModelThatNamesTheWallAreRenamed() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case done
            }

            @Action mutating func go() {
                outputs.done()
            }
        """, holderExtra: """
            @Owned private(set) var front = Front(m: \\Self.$m)
            @Owned private(set) var clock = Clock()

            @Outputs(of: \\Self.$m)
            private mutating func mSaid(_ output: M.Output) {
            }

            @Invariant var fine: Bool { clock.ticks < 3 }
        """, more: """
            @TLAModel
            struct Front {
                @Linked var m: M

                @Action mutating func go() throws {
                    try $m.send(.go)
                }
            }

            @TLAModel
            struct Clock {
                private(set) var ticks = 0
            }
            """)
        let holder = piece(outcome, "HolderWithMStandIn.swift")
        expectStruct(holder, "FrontWithMStandIn", """
            @TLAModel
            struct FrontWithMStandIn {
                @Linked var m: MStandIn

                @Action mutating func go() throws {
                    try $m.send(.go)
                }
            }
            """)
        expectStruct(holder, "HolderWithMStandIn", """
            @TLAModel
            struct HolderWithMStandIn {
                @Linked(capacity: 2) var m = MStandIn()
                @Owned private(set) var front = FrontWithMStandIn(m: \\Self.$m)
                @Owned private(set) var clock = Clock()

                @Outputs(of: \\Self.$m)
                private mutating func mSaid(_ output: MStandIn.Output) {
                }

                @Invariant var fine: Bool { clock.ticks < 3 }
            }
            """)
        #expect(structTokens(holder, "Clock").isEmpty)
        #expect(structTokens(holder, "M").isEmpty)
    }
}
