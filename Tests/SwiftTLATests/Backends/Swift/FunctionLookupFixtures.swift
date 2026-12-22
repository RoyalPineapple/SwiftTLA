import SwiftTLA
import SwiftTLAMacros

/// `replace` maps each key to a new value once; afterwards its guard is false.
@TLAModel
struct GeneratedFunctionStateModel {
    enum Key: Int, CaseIterable, FiniteTLAValueDomain {
        case one = 1, two = 2

        static let finiteValues = allCases
        static var defaultValue: Self { .one }
    }

    private(set) var clock: [Key: Int] = [Key.one: 0, Key.two: 0]

    @Action mutating func replace() throws {
        try #when(clock[Key.one]! == 0)
        clock = Dictionary(uniqueKeysWithValues: Set(Key.allCases).map { key in (key, key == Key.one ? 10 : 20) })
    }
}

/// `read` looks up a key the table does not hold.
@TLAModel
struct MissingFunctionKey {
    private(set) var table: [Int: Int] = [0: 42]
    private(set) var key: Int = 1
    private(set) var result: Int = 0

    @Action mutating func read() {
        result = table[key]!
    }
}
