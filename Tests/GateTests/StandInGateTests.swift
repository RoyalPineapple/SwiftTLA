import SwiftTLAGateCore
import Testing

/// `@Service(standIn:)`: a check and the export answer the service with a model held as a member.
@Suite struct StandInGateTests {
    private static func source(answer: String) -> String {
        """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct Numbers {
            private(set) var given = 0
            @Action mutating func next() -> Int {
                \(answer)
                given = given % 3 + 1
                return given
            }
            @Action func following() -> [Int] {
                return [given, given + 1]
            }
        }

        @TLAModel
        struct Tickets {
            protocol Numbering: Sendable {
                mutating func next() -> Int
                func following() -> [Int]
            }

            @Service(standIn: Numbers.self) var numbers: any Numbering
            private(set) var last = 0
            private(set) var after: [Int] = []
            @Action mutating func take() {
                last = numbers.next()
            }
            @Action mutating func look() {
                after = numbers.following()
            }
            @Invariant var small: Bool { last <= 3 }
        }
        """
    }

    @Test("a service with a stand-in is read as the member that answers it")
    func standInAnswers() {
        let result = Gate.check(source: Self.source(answer: ""), file: "Tickets.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
    }

    @Test("a stand-in's answer never says no, because the app's gateway always answers")
    func standInNeverRefuses() {
        let result = Gate.check(source: Self.source(answer: "try #when(given < 3)"), file: "Tickets.swift")
        let refusal = result.diagnostics.first { $0.message.contains("never says no") }
        #expect(refusal != nil, "\(result.diagnostics.map(\.message))")
        #expect(refusal?.line == 28, "\(String(describing: refusal?.line))")
    }

    @Test("a stand-in with a one-letter protocol and a short name is read the same way")
    func shortNames() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct C {
                private(set) var up = false
                @Action mutating func flip() -> Bool {
                    up.toggle()
                    return up
                }
            }

            @TLAModel
            struct Toss {
                protocol Q: Sendable { mutating func flip() -> Bool }
                @Service(standIn:C.self)var c:any Q
                private(set) var heads = false
                @Action mutating func toss() {
                    heads = c.flip()
                }
                @Reachable var landedHeads: Bool { heads }
            }
            """
        let result = Gate.check(source: source, file: "Toss.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
        #expect(result.models.first { $0.name.swift == "Toss" }?.fields.contains { $0.name.swift == "c" } == true)
    }

    @Test("a stand-in only answers: a process or outputs of its own are refused at the service", arguments: [
        """
            private(set) var n = 0
            @Process private mutating func run() async {
                await tick()
            }
            @Step private mutating func tick() { n = 1 }
        """,
        """
            @Outputs enum Output: Sendable { case noted }
            private(set) var n = 0
            @Action mutating func note() { outputs.noted() }
        """,
    ])
    func standInOnlyAnswers(extra: String) {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Counter {
            \(extra)
                @Action func read() -> Int {
                    return n
                }
            }

            @TLAModel
            struct Reader {
                protocol Counting: Sendable { func read() -> Int }
                @Service(standIn: Counter.self) var counter: any Counting
                private(set) var seen = 0
                @Action mutating func look() {
                    seen = counter.read()
                }
            }
            """
        let result = Gate.check(source: source, file: "Reader.swift")
        let refusal = result.diagnostics.first { $0.message.contains("may only answer requests") }
        #expect(refusal != nil, "\(result.diagnostics.map(\.message))")
    }
}
