import SplitGenCore
import Testing

/// The harness (DESIGN.md, "Pieces of one wall", 3) and the holder's copy (2), on small models.
@Suite struct HarnessAndHolderTests {
    static let item = """
        enum Item: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
            case tea, cake
        }
        """

    static let claim = """
            @AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool> {
                TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }
            }
        """

    @Test func anActionWithSeveralParametersGetsOneMessageStructAndItsGuards() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case placed(item: Item)
            }

            private(set) var busy = false
            private(set) var limit = 2

            @Action mutating func place(_ item: Item, @In(1...3) count: Int, for table: Bool) throws {
                try #when(count <= limit)
                try #when(!busy, "busy")
                outputs.placed(item: item)
            }
        """, more: Self.item)
        expectStruct(piece(outcome, "MHarness.swift"), "MHarness", """
            @TLAModel
            struct MHarness {
                struct Place: Hashable, Sendable, FormalCollectionElement {
                    let item: Item
                    let count: Int
                    let table: Bool
                }

                @Owned private(set) var m = M()
                private(set) var door: [Place] = []
                private(set) var deliveredParity = false
                private(set) var senderBrokeAGuard = false

                @Action mutating func sendPlace(item: Item, @In(1...3) count: Int, table: Bool) throws {
                    try #when(!senderBrokeAGuard && door.count < 2)
                    door.append(Place(item: item, count: count, table: table))
                }

                @Fair @Action mutating func deliver() throws {
                    try #when(!senderBrokeAGuard && !door.isEmpty)
                    let message = door[0]
                    try #when(message.count <= m.limit)
                    try #when(!m.busy)
                    try m.place(message.item, count: message.count, for: message.table)
                    door.remove(at: 0)
                    deliveredParity = !deliveredParity
                }

                @Fair @Action mutating func setAsideRefused() throws {
                    try #when(!senderBrokeAGuard && !door.isEmpty)
                    let message = door[0]
                    try #when(!(message.count <= m.limit) || m.busy)
                    senderBrokeAGuard = true
                }

                @Outputs(of: \\Self.m)
                private mutating func mSaid(_ output: M.Output) {
                }

            \(Self.claim)
            }
            """)
    }

    @Test func twoActionsShareOneMessageWithAKind() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case done
            }

            private(set) var open = true

            @Action mutating func order(_ item: Item) throws {
                try #when(open)
                outputs.done()
            }

            @Action mutating func cancel(_ item: Item, all: Bool) {
                outputs.done()
            }

            @Action mutating func close(@In([2, 3]) after: Int) {
                open = false
            }

            @Step private mutating func tidy() {
                open = true
            }
        """, more: Self.item)
        expectStruct(piece(outcome, "MHarness.swift"), "MHarness", """
            @TLAModel
            struct MHarness {
                enum Kind: Hashable, Sendable, CaseIterable, FormalCollectionElement {
                    case order, cancel, close
                }

                struct Message: Hashable, Sendable, FormalCollectionElement {
                    let kind: Kind
                    let item: Item
                    let all: Bool
                    let after: Int
                }

                @Owned private(set) var m = M()
                private(set) var door: [Message] = []
                private(set) var deliveredParity = false
                private(set) var senderBrokeAGuard = false

                @Action mutating func sendOrder(item: Item) throws {
                    try #when(!senderBrokeAGuard && door.count < 2)
                    door.append(Message(kind: .order, item: item, all: false, after: 2))
                }

                @Action mutating func sendCancel(item: Item, all: Bool) throws {
                    try #when(!senderBrokeAGuard && door.count < 2)
                    door.append(Message(kind: .cancel, item: item, all: all, after: 2))
                }

                @Action mutating func sendClose(@In([2, 3]) after: Int) throws {
                    try #when(!senderBrokeAGuard && door.count < 2)
                    door.append(Message(kind: .close, item: Item.allCases[0], all: false, after: after))
                }

                @Fair @Action mutating func deliverOrder() throws {
                    try #when(!senderBrokeAGuard && !door.isEmpty)
                    let message = door[0]
                    try #when(message.kind == .order)
                    try #when(m.open)
                    try m.order(message.item)
                    door.remove(at: 0)
                    deliveredParity = !deliveredParity
                }

                @Fair @Action mutating func setAsideRefusedOrder() throws {
                    try #when(!senderBrokeAGuard && !door.isEmpty)
                    let message = door[0]
                    try #when(message.kind == .order)
                    try #when(!m.open)
                    senderBrokeAGuard = true
                }

                @Fair @Action mutating func deliverCancel() throws {
                    try #when(!senderBrokeAGuard && !door.isEmpty)
                    let message = door[0]
                    try #when(message.kind == .cancel)
                    m.cancel(message.item, all: message.all)
                    door.remove(at: 0)
                    deliveredParity = !deliveredParity
                }

                @Fair @Action mutating func deliverClose() throws {
                    try #when(!senderBrokeAGuard && !door.isEmpty)
                    let message = door[0]
                    try #when(message.kind == .close)
                    m.close(after: message.after)
                    door.remove(at: 0)
                    deliveredParity = !deliveredParity
                }

                @Outputs(of: \\Self.m)
                private mutating func mSaid(_ output: M.Output) {
                }

            \(Self.claim)
            }
            """)
        // The stand-in keeps both actions and the step; the guard on a dropped field is gone.
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(standIn.contains("@Action mutating func cancel(_ item: Item, all: Bool)"))
        #expect(standIn.contains("@Step private mutating func tidy()"))
        #expect(!standIn.contains("try #when(open)\n"))
    }

    @Test func aGuardOnAPrivateHelperRefusesTheWall() {
        let outcome = split("""
            private(set) var open = true

            @Action mutating func order() throws {
                try #when(isOpen())
            }

            private func isOpen() -> Bool { open }
        """)
        guard case .refused(let refusal)? = outcome else {
            Issue.record("expected a refusal, got \(String(describing: outcome))")
            return
        }
        #expect(refusal.message.contains("private to M"))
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
