// Lookup 0 misses both tables. Lookup 1 finds both values. No mixed pair is possible.
@TLAModel struct Statuses {
    enum Status: String, NoneEncodedOptionalElement { case ready }
    private(set) var current: Status? = nil
    private(set) var number: Int? = nil
    private(set) var entries: [Int: Status] = [1: .ready]
    private(set) var numbers: [Int: Int] = [1: 4]

    @Action mutating func read(@In(0...1) key: Int) {
        current = entries[key]
        number = numbers[key]
    }

    @Invariant var together: Bool { (current == nil) == (number == nil) }
    @Invariant var found: Bool { current == nil || (current! == .ready && number! == 4) }
}
