import SwiftTLA
import SwiftTLAMacros

/// One-key dictionary changes. `cursor` walks up and down so a long walk meets every key present and absent.
///
/// `stride` stays small: an action runs as the author's Swift method, where an overflowing sum would stop the
/// process instead of being reported.
@TLAModel
struct DictionaryKeySteps {
    private(set) var table: [Int: Int] = [1: 100]
    private(set) var flags: [Bool: Int] = [:]
    private(set) var cursor: Int = #anyOf(0...2)
    private(set) var stride: Int = #anyOf(Set([1, 2]))

    @Action mutating func put() throws {
        try #when(cursor < 5)
        table.updateValue(cursor + 10, forKey: cursor)
        cursor += 1
    }

    // The key is present after `put` and absent otherwise; the value differs from the one `put` wrote.
    @Action mutating func overwrite() {
        table.updateValue(cursor + 20, forKey: cursor)
    }

    @Action mutating func drop() {
        table.removeValue(forKey: cursor)
    }

    @Action mutating func dropPresent() throws {
        try #when(table.keys.contains(cursor))
        table.removeValue(forKey: cursor)
    }

    // The value is computed, whether or not the key is present.
    @Action mutating func putSum() {
        table.updateValue(cursor + stride, forKey: cursor)
    }

    // The key is computed.
    @Action mutating func dropSum() {
        table.removeValue(forKey: cursor + stride)
    }

    @Action mutating func flag() {
        flags.updateValue(cursor, forKey: cursor > 1)
    }

    @Action mutating func unflag() {
        flags.removeValue(forKey: cursor > 1)
    }

    // Two dictionaries change in one step: a key moves from one to the other.
    @Action mutating func move() throws {
        try #when(table.keys.contains(cursor))
        flags.updateValue(table[cursor]!, forKey: cursor > 1)
        table.removeValue(forKey: cursor)
    }

    // A removal and then an insertion of the same dictionary: the value moves to the next key.
    @Action mutating func shift() throws {
        try #when(table.keys.contains(cursor))
        let value = table[cursor]!
        table.removeValue(forKey: cursor)
        table.updateValue(value, forKey: cursor + 1)
    }

    @Action mutating func pair() {
        table.updateValue(0, forKey: cursor)
        table.updateValue(1, forKey: cursor + 1)
    }

    // The key and the value are both computed; the key's sum is evaluated first.
    @Action mutating func putBoth() {
        table.updateValue(stride + cursor, forKey: cursor + stride)
    }

    @Action mutating func rewind() throws {
        try #when(cursor > 0)
        cursor -= 1
    }
}

/// A dictionary that grows and shrinks one key at a time. `count` is the number of keys.
///
/// Each of the three keys is absent, or maps to 0 or 1: 27 reachable states.
@TLAModel
struct GrowingDictionary {
    private(set) var entries: [Int: Int] = [:]
    private(set) var count: Int = 0

    @Action mutating func add(@In(0...2) key: Int) throws {
        try #when(!entries.keys.contains(key))
        entries.updateValue(0, forKey: key)
        count += 1
    }

    @Action mutating func replace(@In(0...2) key: Int, @In(0...1) value: Int) throws {
        try #when(entries.keys.contains(key))
        entries.updateValue(value, forKey: key)
    }

    @Action mutating func drop(@In(0...2) key: Int) throws {
        try #when(entries.keys.contains(key))
        entries.removeValue(forKey: key)
        count -= 1
    }

    @Action mutating func dropAbsent(@In(0...2) key: Int) throws {
        try #when(!entries.keys.contains(key))
        entries.removeValue(forKey: key)
    }

    @TLAName("CountsKeys") @Invariant var countsKeys: Bool { entries.keys.count == count }
    @TLAName("ValuesAreBits") @Invariant var valuesAreBits: Bool { entries.keys.allSatisfy { key in entries[key]! <= 1 } }
}

/// Direct Swift subscript writes can insert missing keys, including in a dictionary stored in a record field.
@TLAModel
struct DictionarySubscriptUpdates {
    struct Box: Hashable, Sendable {
        var entries: [[Int]: Int]
        let tag: Int
    }

    private(set) var box: Box = Box(entries: [[0]: 10], tag: 7)
    private(set) var table: [Int: Int] = [0: 10]
    private(set) var row: [Int] = [10, 20]
    private(set) var stage: Int = 0

    @Action mutating func insert() throws {
        try #when(stage == 0)
        box.entries[[1]] = 20
        table[1] = 20
        row[1] = 30
        stage = 1
    }

    @Action mutating func overwrite() throws {
        try #when(stage == 1)
        box.entries[[0]] = 40
        table[0] = 40
        row[0] = 40
        stage = 2
    }

    @Invariant var exactUpdates: Bool {
        box.tag == 7 && (stage == 0 ? box.entries == [[0]: 10] && table == [0: 10] && row == [10, 20]
            : stage == 1 ? box.entries == [[0]: 10, [1]: 20] && table == [0: 10, 1: 20] && row == [10, 30]
            : stage == 2 && box.entries == [[0]: 40, [1]: 20] && table == [0: 40, 1: 20] && row == [40, 30])
    }
}

/// Counts how often each value occurs in the configured input, then forgets the values that occurred once.
@TLAModel
struct SequentialTally {
    package let input: [Int]

    private(set) var pending: [Int]
    private(set) var tally: [Int: Int] = [:]
    private(set) var cursor: Int = 0

    init(input: [Int]) {
        self.input = input
        pending = input
    }

    @TLAName("tally") @Process
    private static func run() async throws {
        while try await count() {}
        while try await prune() {}
    }

    @Step private mutating func count() -> Bool {
        if pending.count > 0 {
            if tally.keys.contains(pending[0]) {
                tally.updateValue(tally[pending[0]]! + 1, forKey: pending[0])
            } else {
                tally.updateValue(1, forKey: pending[0])
            }
            pending = Array(pending.dropFirst())
            return true
        } else {
            return false
        }
    }

    @Step private mutating func prune() -> Bool {
        if cursor <= 2 {
            if tally.keys.contains(cursor) && tally[cursor]! == 1 {
                tally.removeValue(forKey: cursor)
            }
            cursor += 1
            return true
        } else {
            return false
        }
    }
}
