import SwiftTLA
import SwiftTLAMacros

/// A binder of each kind the syntax parser names itself, and two authored arms. A sequence map,
/// a choice, an immutable step value and a predicate all retain their lexical scope.
@TLAModel
struct SourceLayoutModel {
    var position = 0
    var total = 0

    @Assumption var validSequence: Bool { [1, 2].map { $0 * 2 } == [2, 4] }

    @Process("sourceLayoutModel", label: "SourceLayoutModel") mutating func run() async {
        await advance()
        await adjust()
    }

    @TLAName("advance") mutating func advance() {
        let selected = oneOf(1...2)
        let doubled = selected + selected
        let allowed = oneOf([1, 2, 3, 4].filter { $0 <= doubled })
        position = allowed
    }

    @TLAName("adjust") mutating func adjust() {
        if oneOf([true, false]) {
            require(total < 3)
            total += 1
        } else {
            require(total > 0)
            total -= 1
        }
    }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("bounded", checking: [], deadlock: nil)]
    }
}
