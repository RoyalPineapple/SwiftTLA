import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct NestedUnionPresence {
    struct Number: Hashable { let value: Int }
    struct Empty: Hashable { let missing: Bool }
    typealias Entry = OneOf<Number, Empty>

    private(set) var entry: Entry

    init() { entry = Entry.first(Number(value: 3)) }

    static func canRead(_ value: Entry) -> Bool {
        value.firstValue != nil && value.firstValue!.value > 0
    }

    @TLAName("Read") @Action mutating func read() throws {
        try #when(Self.canRead(entry))
        entry = Entry.second(Empty(missing: true))
    }

    @TLAName("Reset") @Action mutating func reset() throws {
        try #when(entry.secondValue != nil && entry.firstValue == nil)
        entry = Entry.first(Number(value: 3))
    }
}
