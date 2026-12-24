import SplitGenCore
import Testing

/// The rules the attacks forced on the stand-in (DESIGN.md, "Rules the generator and the kit must follow", R1 to R4
/// and R7), each on a small model.
@Suite struct AttackRuleTests {
    // MARK: R1 guards stay

    @Test func aFieldReadByAPublicActionsGuardIsKeptWithTheGuard() {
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

                private(set) var open = true

                @Action mutating func serve(table: Bool) throws {
                    try #when(open, "closed")
                    outputs.served(table: table)
                }

                @Action mutating func close() {
                    open = false
                }
            }
            """)
        #expect(standIn.contains("//   kept open: decides a refusal at System.swift:14"))
    }

    @Test func theSetOfAChoiceInAnActionIsKept() {
        // RedTeamChoice: a `#oneOf` over an empty shelf refuses.
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case fresh
                case stale
            }

            private(set) var shelf: [Bool] = []

            @Action mutating func take() throws {
                let pick = try #oneOf(shelf)
                if pick {
                    outputs.fresh()
                } else {
                    outputs.stale()
                }
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(standIn.contains("private(set) var shelf: [Bool] = []"))
        #expect(standIn.contains("let pick = try #oneOf(shelf)"))
        #expect(!standIn.contains("split-gen: unfair"))
    }

    @Test func whatDecidesWhetherARefusingCallIsReachedIsKept() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case done
            }

            private(set) var strict = false
            private(set) var count = 0

            @Action mutating func go() throws {
                if strict {
                    try check()
                }
                outputs.done()
            }

            @Action mutating func toggle() {
                strict = !strict
                count += 1
            }

            private func check() throws {
                try #when(count < 2)
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(standIn.contains("private(set) var strict = false"))
        #expect(standIn.contains("private(set) var count = 0"))
        #expect(standIn.contains("if strict {"))
        #expect(standIn.contains("try #when(count < 2)"))
    }

    @Test func aSendIsNotARefusalSoWhatDecidesItIsDropped() {
        // A full queue holds a send back; it does not refuse. The step is unfair instead (R4).
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case done
            }

            @Linked var helper = Helper()
            private(set) var calls = 0

            @Action mutating func go() throws {
                if calls == 0 {
                    try $helper.send(.ping)
                }
                calls += 1
                outputs.done()
            }
        """, more: """
            @TLAModel
            struct Helper {
                @Action mutating func ping() {
                }
            }
            """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(!standIn.contains("var calls"))
        #expect(standIn.contains("// split-gen: unfair go because lost a send to helper at System.swift:16"))
    }

    // MARK: R2 returns are sinks

    @Test func aValueAStepReturnsKeepsWhatItReads() {
        // RedTeamProcessBranch: the process branches on what `look` returns.
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case lit
                case dark
            }

            private(set) var wired = false
            private(set) var tips = 0

            @Process private static func run() async throws {
                while true {
                    let on = try await look()
                    if on {
                        try await shine()
                    } else {
                        try await rest()
                    }
                }
            }

            @Step private mutating func look() -> Bool {
                tips += 1
                return wired && tips > 2
            }

            @Step private mutating func shine() {
                outputs.lit()
            }

            @Step private mutating func rest() {
                outputs.dark()
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(standIn.contains("private(set) var wired = false"))
        #expect(standIn.contains("private(set) var tips = 0"))
        #expect(standIn.contains("return wired && tips > 2"))
    }

    @Test func aValueActionIsATypedRequestTheHarnessRefuses() {
        // RedTeamReserve: the answer leaves as a return value; the harness would need a process to ask for it.
        let outcome = split("""
            private(set) var available = 2

            @Action mutating func reserve() throws -> Bool {
                let accepted = available > 0
                return accepted
            }
        """)
        guard case .refused(let refusal)? = outcome else {
            Issue.record("expected a refusal, got \(String(describing: outcome))")
            return
        }
        #expect(refusal.message.contains("returns a value"))
    }

    // MARK: R3 a guard is split at its top-level &&

    @Test func aStepGuardLosesOnlyTheConjunctsOnDroppedState() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case served(table: Int)
            }

            private(set) var queue: [Int] = []
            private(set) var tired = false

            @Action mutating func arrive(@In(1...2) table: Int) {
                queue.append(table)
            }

            @Process private static func work() async throws {
                while true {
                    try await serve()
                }
            }

            @Step private mutating func serve() throws {
                try #when(!queue.isEmpty && !tired, "nobody waits")
                outputs.served(table: queue[0])
                queue.remove(at: 0)
                tired = !tired
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(standIn.contains("try #when(!queue.isEmpty, \"nobody waits\")"))
        #expect(standIn.contains("removed guard conjunct System.swift:25 `!tired`"))
    }

    @Test func aGuardWithAnOrIsRemovedWhole() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case beat
            }

            private(set) var on = false
            private(set) var tired = false

            @Action mutating func flip() {
                on = !on
                tired = !tired
            }

            @Process private static func work() async throws {
                while true {
                    try await tick()
                }
            }

            @Step private mutating func tick() throws {
                try #when(on || tired)
                outputs.beat()
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(!standIn.contains("try #when("))
        #expect(standIn.contains("removed guard conjunct System.swift:26 `on || tired`"))
    }

    // MARK: R4 freed steps are unfair

    @Test func aStepThatLostAGuardOrChoosesIsMarkedUnfairAndListed() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case beat
                case loud
            }

            private(set) var level = 0

            @Fair @Action mutating func raise() {
                if level < 2 {
                    level += 1
                } else {
                    outputs.loud()
                }
            }

            @Process private static func work() async throws {
                while true {
                    try await tick()
                }
            }

            @Step private mutating func tick() throws {
                try #when(level > 0)
                level -= 1
                outputs.beat()
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case beat
                    case loud
                }

                @Action mutating func raise() throws {
                    if try #oneOf([true, false]) {
                    } else {
                        outputs.loud()
                    }
                }

                @Process private static func work() async throws {
                    while true {
                        try await tick()
                    }
                }

                @Unfair @Step private mutating func tick() throws {
                    outputs.beat()
                }
            }
            """)
        #expect(standIn.contains("// split-gen: unfair raise because chooses over dropped state at System.swift:15 [@Fair removed"))
        #expect(standIn.contains("// split-gen: unfair tick because lost the guard conjunct `level > 0` at System.swift:29 [@Unfair added]"))
    }

    @Test func aStepThatDropsAChoiceIsUnfair() {
        // RedTeamStuckChoice: the beat's `#oneOf` over an empty array never lets it run.
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case tick
            }

            private(set) var slots: [Bool] = []
            private(set) var marked = false

            @Process private static func run() async throws {
                while true {
                    try await beat()
                }
            }

            @Step private mutating func beat() throws {
                let slot = try #oneOf(slots)
                if slot {
                    marked = true
                }
                outputs.tick()
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        #expect(standIn.contains("@Unfair @Step private mutating func beat()"))
        #expect(standIn.contains("// split-gen: unfair beat because chooses over dropped state at System.swift:21"))
    }

    @Test func aHelperThatLostAGuardMakesItsCallerUnfairAndTheModelsFairnessGoes() {
        let fairModel = SplitGen.generate([SourceFile(name: "System.swift", text: """
            import SwiftTLA

            @Fair @TLAModel
            struct M {
                @Outputs
                enum Output: Hashable, Sendable {
                    case beat
                }

                private(set) var level = 0

                @Action mutating func raise() {
                    level += 1
                }

                @Process private static func work() async throws {
                    while true {
                        try await tick()
                    }
                }

                @Step private mutating func tick() throws {
                    try settle()
                    outputs.beat()
                }

                private mutating func settle() throws {
                    try #when(level > 0)
                    level -= 1
                }
            }

            @TLAModel
            struct Holder {
                @Linked var m = M()

                @Outputs(of: \\Self.$m)
                private mutating func mSaid(_ output: M.Output) {
                    switch output {
                    case .beat: break
                    }
                }
            }
            """)]).first?.outcome
        let standIn = piece(fairModel, "MStandIn.swift")
        #expect(standIn.contains("@Unfair @Step private mutating func tick()"))
        #expect(standIn.contains("lost the guard conjunct `level > 0` at System.swift:28 (in `settle`)"))
        #expect(standIn.contains("removed @Fair on M (the whole next step)"))
        #expect(structTokens(standIn, "MStandIn").first == "@")
        #expect(!structTokens(standIn, "MStandIn").prefix(3).contains("Fair"))
    }

    // MARK: R7 a choice in a process body goes in a step

    @Test func aBranchOfAProcessBodyOnDroppedStateBecomesAChoiceStep() {
        let outcome = split("""
            @Outputs
            enum Output: Hashable, Sendable {
                case lit
            }

            private(set) var wired = false

            @Action mutating func wire() {
                wired = true
            }

            @Process private mutating func run() async throws {
                if wired {
                    outputs.lit()
                }
            }
        """)
        let standIn = piece(outcome, "MStandIn.swift")
        expectStruct(standIn, "MStandIn", """
            @TLAModel
            struct MStandIn {
                @Outputs
                enum Output: Hashable, Sendable {
                    case lit
                }

                @Action mutating func wire() {
                }

                @Process private mutating func run() async throws {
                    let splitChoice1 = try await splitChoice1()
                    if splitChoice1 {
                        outputs.lit()
                    }
                }

                @Unfair @Step private mutating func splitChoice1() throws -> Bool {
                    let choice = try #oneOf([true, false])
                    return choice
                }
            }
            """)
        #expect(standIn.contains("// split-gen: unfair splitChoice1 because chooses over dropped state at System.swift:18"))
        // The choice step is a member of its own, after a blank line.
        #expect(standIn.contains("    }\n\n    /// R7: the choice at"))
    }
}
