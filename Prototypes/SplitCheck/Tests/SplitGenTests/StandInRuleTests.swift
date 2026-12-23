import SplitGenCore
import Testing

/// Each rule of the stand-in (DESIGN.md, "Pieces of one wall", 1), on a small model.
@Suite struct StandInRuleTests {
    @Test func dataFlowKeepsFieldsThroughALetAndAPatternBinding() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case said(value: Int)
            }

            enum Box: Hashable, Sendable {
                case empty
                case full(value: Int)
            }

            private(set) var source = 0
            private(set) var box: Box = .empty
            private(set) var noise = 0

            @Action mutating func put() {
                let copy = source
                box = .full(value: copy)
                noise += 1
            }

            @Action mutating func bump() {
                source += 1
            }

            @Action mutating func say() {
                switch box {
                case .full(let value):
                    outputs.said(value: value)
                case .empty: break
                }
            }

            @Invariant var small: Bool { noise < 3 }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case said(value: Int)
                }

                enum Box: Hashable, Sendable {
                    case empty
                    case full(value: Int)
                }

                private(set) var source = 0
                private(set) var box: Box = .empty

                @Action mutating func put() {
                    let copy = source
                    box = .full(value: copy)
                }

                @Action mutating func bump() {
                    source += 1
                }

                @Action mutating func say() {
                    switch box {
                    case .full(let value):
                        outputs.said(value: value)
                    case .empty: break
                    }
                }
            }
            """)
        #expect(standIn.contains("dropped noise: never leaves in an output"))
    }

    @Test func controlFlowDoesNotKeepAFieldAndAnIfLeftEmptyIsRemoved() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case done
                case big
            }

            private(set) var count = 0
            private(set) var flag = false

            @Action mutating func tick() {
                if count > 2 {
                    flag = true
                } else {
                    flag = false
                }
                count += 1
                if count > 3 {
                    outputs.big()
                }
                outputs.done()
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case done
                    case big
                }

                @Action mutating func tick() throws {
                    if try #oneOf([true, false]) {
                        outputs.big()
                    }
                    outputs.done()
                }
            }
            """)
        #expect(standIn.contains("removed System.swift:16 `if count > 2`"))
        #expect(standIn.contains("// System.swift:22 count > 3"))
        #expect(standIn.contains("dropped count: never leaves in an output; tested at System.swift:22 -> free choice"))
    }

    @Test func switchOnADroppedFieldBecomesANestedChoice() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case calm
                case busy
            }

            enum Mood: Hashable, Sendable {
                case calm, busy, closed, away
            }

            private(set) var mood: Mood = .calm

            @Action mutating func change(_ next: Mood) {
                mood = next
            }

            @Action mutating func ask() {
                switch mood {
                case .calm:
                    outputs.calm()
                case .busy:
                    outputs.busy()
                case .closed:
                    break
                case .away:
                    outputs.busy()
                    outputs.calm()
                }
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case calm
                    case busy
                }

                enum Mood: Hashable, Sendable {
                    case calm, busy, closed, away
                }

                @Action mutating func change(_ next: Mood) {
                }

                @Action mutating func ask() throws {
                    if try #oneOf([true, false]) {
                        outputs.calm()
                    } else if try #oneOf([true, false]) {
                        outputs.busy()
                    } else if try #oneOf([true, false]) {
                    } else {
                        outputs.busy()
                        outputs.calm()
                    }
                }
            }
            """)
        #expect(standIn.contains("replaced System.swift:23 `switch mood` -> free choice"))
    }

    @Test func aSwitchWhoseLastCaseDoesNothingEndsWithoutAnElse() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case calm
            }

            private(set) var on = false

            @Action mutating func flip() {
                on = !on
            }

            @Action mutating func ask() throws {
                switch on {
                case true: outputs.calm()
                case false: break
                }
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case calm
                }

                @Action mutating func flip() {
                }

                @Action mutating func ask() throws {
                    if try #oneOf([true, false]) {
                        outputs.calm()
                    }
                }
            }
            """)
    }

    @Test func aLoopOverADroppedFieldRefusesTheWall() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case seen
            }

            private(set) var stock = [1, 2]

            @Action mutating func count() {
                for item in stock where item > 0 {
                    outputs.seen()
                }
            }
        """)
        guard case .refused(let refusal)? = outcome else {
            Issue.record("expected a refusal, got \(String(describing: outcome))")
            return
        }
        #expect(refusal.message.contains("System.swift:14: the loop `for item in stock where item > 0`"))
    }

    @Test func aWhileLoopOverADroppedFieldRefusesTheWall() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case seen
            }

            private(set) var left = 2

            @Action mutating func count() {
                while left > 0 {
                    left -= 1
                    outputs.seen()
                }
            }
        """)
        guard case .refused(let refusal)? = outcome else {
            Issue.record("expected a refusal, got \(String(describing: outcome))")
            return
        }
        #expect(refusal.message.contains("the loop `while left > 0`"))
    }

    @Test func aDroppedGuardIsRemovedAndRecorded() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case served(table: Bool)
            }

            private(set) var open = true

            @Action mutating func serve(table: Bool) throws {
                try #when(open, "closed")
                outputs.served(table: table)
            }

            @Action mutating func close() {
                open = false
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case served(table: Bool)
                }

                @Action mutating func serve(table: Bool) throws {
                    outputs.served(table: table)
                }

                @Action mutating func close() {
                }
            }
            """)
        #expect(standIn.contains("removed guard System.swift:14 `try #when(open, \"closed\")`"))
        #expect(standIn.contains("dropped open: never leaves in an output; guard at System.swift:14 removed"))
        // The harness still tests the real guard.
        let harness = piece(outcome, "MHarness.swift")
        #expect(harness.contains("try #when(m.open)"))
        #expect(harness.contains("try #when(!m.open)"))
    }

    @Test func aLinkedMemberWhoseOutputsOnlyChangeDroppedFieldsIsDropped() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case served
            }

            @Linked var helper = Helper()
            private(set) var calls = 0

            @Action mutating func serve() throws {
                try $helper.send(.ping)
                outputs.served()
            }

            @Outputs(of: \\Self.$helper)
            private mutating func helperSaid(_ output: Helper.Output) {
                switch output {
                case .pong: calls += 1
                }
            }
        """, more: """
            @TLAModel
            struct Helper {
                @Outputs
                enum Output: Hashable, Sendable {
                    case pong
                }

                @Action mutating func ping() {
                    outputs.pong()
                }
            }
            """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case served
                }

                @Action mutating func serve() throws {
                    outputs.served()
                }
            }
            """)
        #expect(standIn.contains("dropped helper: its outputs only change dropped fields"))
    }

    @Test func aLinkedMemberWhoseOutputsReachAnOutputIsKept() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case served(count: Int)
            }

            @Linked var helper = Helper()
            private(set) var calls = 0

            @Action mutating func serve() throws {
                try $helper.send(.ping(calls: calls))
            }

            @Outputs(of: \\Self.$helper)
            private mutating func helperSaid(_ output: Helper.Output) {
                switch output {
                case .pong(let count): outputs.served(count: count)
                }
            }
        """, more: """
            @TLAModel
            struct Helper {
                @Outputs
                enum Output: Hashable, Sendable {
                    case pong(count: Int)
                }

                @Action mutating func ping(calls: Int) {
                    outputs.pong(count: calls)
                }
            }
            """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(standIn.contains("@Linked var helper = Helper()"))
        #expect(standIn.contains("private(set) var calls = 0"))
        #expect(standIn.contains("try $helper.send(.ping(calls: calls))"))
    }

    @Test func aValueHandedFromStepToStepThroughAProcessKeepsItsSource() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case served(table: Int)
            }

            private(set) var queue: [Int] = [1]
            private(set) var tips = 0

            @Action mutating func arrive(@In(1...2) table: Int) {
                queue.append(table)
            }

            @Process private static func work() async throws {
                while true {
                    let table = try await take()
                    try await serve(table)
                }
            }

            @Step private mutating func take() throws -> Int {
                try #when(!queue.isEmpty)
                let table = queue[0]
                queue.remove(at: 0)
                tips += 1
                return table
            }

            @Step private mutating func serve(_ table: Int) {
                outputs.served(table: table)
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case served(table: Int)
                }

                private(set) var queue: [Int] = [1]

                @Action mutating func arrive(@In(1...2) table: Int) {
                    queue.append(table)
                }

                @Process private static func work() async throws {
                    while true {
                        let table = try await take()
                        try await serve(table)
                    }
                }

                @Step private mutating func take() throws -> Int {
                    try #when(!queue.isEmpty)
                    let table = queue[0]
                    queue.remove(at: 0)
                    return table
                }

                @Step private mutating func serve(_ table: Int) {
                    outputs.served(table: table)
                }
            }
            """)
    }

    @Test func aStepWhoseResultDependsOnDroppedStateRefusesTheWall() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case served
            }

            private(set) var tips = 0

            @Process private static func work() async throws {
                while true {
                    let rich = try await count()
                    if rich {
                        try await serve()
                    }
                }
            }

            @Step private mutating func count() -> Bool {
                tips += 1
                return tips > 2
            }

            @Step private mutating func serve() {
                outputs.served()
            }
        """)
        guard case .refused(let refusal)? = outcome else {
            Issue.record("expected a refusal, got \(String(describing: outcome))")
            return
        }
        #expect(refusal.message.contains("count"))
    }
}
