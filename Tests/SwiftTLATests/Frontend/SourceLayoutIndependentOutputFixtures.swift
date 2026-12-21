import SwiftTLA
import SwiftTLAMacros

/// A binder of each kind the syntax parser names itself, and two authored arms. A sequence map,
/// a choice, an immutable step value and a predicate all retain their lexical scope.
@TLAModel
struct SourceLayoutModel {
    private(set) var cursor = 0
    private(set) var total = 0

    @Assumption var validSequence: Bool { [1, 2].map { $0 * 2 } == [2, 4] }

    @TLAName("sourceLayoutModel") @Process private static func run() async throws {
        try await advance()
        try await adjust()
    }

    @TLAName("advance") @Step private mutating func advance() throws {
        let selected = try #oneOf(1...2)
        let doubled = selected + selected
        let allowed = try #oneOf([1, 2, 3, 4].filter { $0 <= doubled })
        cursor = allowed
    }

    @TLAName("adjust") @Step private mutating func adjust() throws {
        if try #oneOf([true, false]) {
            try #when(total < 3)
            total += 1
        } else {
            try #when(total > 0)
            total -= 1
        }
    }
}

extension SourceLayoutModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("bounded", checking: [], deadlock: nil)]
    }
}
