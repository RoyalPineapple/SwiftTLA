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
}
