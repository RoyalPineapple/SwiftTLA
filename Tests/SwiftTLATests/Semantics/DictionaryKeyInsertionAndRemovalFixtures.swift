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
    private(set) var cursor: Int = anyOf(0...2)
    private(set) var stride: Int = anyOf(Set([1, 2]))

    @Action("put") mutating func put() throws {
        try require(cursor < 5)
        table.updateValue(cursor + 10, forKey: cursor)
        cursor += 1
    }

    // The key is present after `put` and absent otherwise; the value differs from the one `put` wrote.
    @Action("overwrite") mutating func overwrite() {
        table.updateValue(cursor + 20, forKey: cursor)
    }

    @Action("drop") mutating func drop() {
        table.removeValue(forKey: cursor)
    }

    @Action("dropPresent") mutating func dropPresent() throws {
        try require(table.keys.contains(cursor))
        table.removeValue(forKey: cursor)
    }

    // The value is computed, whether or not the key is present.
    @Action("putSum") mutating func putSum() {
        table.updateValue(cursor + stride, forKey: cursor)
    }

    // The key is computed.
    @Action("dropSum") mutating func dropSum() {
        table.removeValue(forKey: cursor + stride)
    }

    @Action("flag") mutating func flag() {
        flags.updateValue(cursor, forKey: cursor > 1)
    }

    @Action("unflag") mutating func unflag() {
        flags.removeValue(forKey: cursor > 1)
    }

    // Two dictionaries change in one step: a key moves from one to the other.
    @Action("move") mutating func move() throws {
        try require(table.keys.contains(cursor))
        flags.updateValue(table[cursor]!, forKey: cursor > 1)
        table.removeValue(forKey: cursor)
    }

    // A removal and then an insertion of the same dictionary: the value moves to the next key.
    @Action("shift") mutating func shift() throws {
        try require(table.keys.contains(cursor))
        let value = table[cursor]!
        table.removeValue(forKey: cursor)
        table.updateValue(value, forKey: cursor + 1)
    }

    @Action("pair") mutating func pair() {
        table.updateValue(0, forKey: cursor)
        table.updateValue(1, forKey: cursor + 1)
    }

    // The key and the value are both computed; the key's sum is evaluated first.
    @Action("putBoth") mutating func putBoth() {
        table.updateValue(stride + cursor, forKey: cursor + stride)
    }

    @Action("rewind") mutating func rewind() throws {
        try require(cursor > 0)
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

    @Action("add") mutating func add(@In(0...2) key: Int) throws {
        try require(!entries.keys.contains(key))
        entries.updateValue(0, forKey: key)
        count += 1
    }

    @Action("replace") mutating func replace(@In(0...2) key: Int, @In(0...1) value: Int) throws {
        try require(entries.keys.contains(key))
        entries.updateValue(value, forKey: key)
    }

    @Action("drop") mutating func drop(@In(0...2) key: Int) throws {
        try require(entries.keys.contains(key))
        entries.removeValue(forKey: key)
        count -= 1
    }

    @Action("dropAbsent") mutating func dropAbsent(@In(0...2) key: Int) throws {
        try require(!entries.keys.contains(key))
        entries.removeValue(forKey: key)
    }

    @Invariant("CountsKeys") var countsKeys: Bool { entries.keys.count == count }
    @Invariant("ValuesAreBits") var valuesAreBits: Bool { entries.keys.allSatisfy { key in entries[key]! <= 1 } }
}

/// Counts how often each value occurs in the configured input, then forgets the values that occurred once.
@TLAModel
struct SequentialTally {
    @TLADomain(Sequences(of: IntRange(0, through: 2))) package let input: [Int]

    private(set) var pending: [Int]
    private(set) var tally: [Int: Int] = [:]
    private(set) var cursor: Int = 0

    init(input: [Int]) {
        self.input = input
        pending = input
    }

    @Process("tally", label: "SequentialTally")
    private static func run() async throws {
        while try await count() {}
        while try await prune() {}
    }

    private mutating func count() -> Bool {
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

    private mutating func prune() -> Bool {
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
