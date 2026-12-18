import SwiftTLA
import SwiftTLAMacros

/// One-member set changes. `cursor` walks up and down so a long walk revisits every case.
@TLAModel
struct InPlaceSetSteps {
    private(set) var members: Set<Int> = Set<Int>([])
    private(set) var cursor: Int = #anyOf(0...2)
    private(set) var stride: Int = #anyOf(Set<Int>([1, 9223372036854775807]))

    @Action mutating func insert() throws {
        try #when(cursor < 6)
        members.insert(cursor)
        cursor = cursor + 1
    }

    @Action mutating func remove() { members.remove(cursor) }

    @Action mutating func removePresent() throws {
        try #when(members.contains(cursor))
        members.remove(cursor)
    }

    @Action mutating func insertSum() { members.insert(cursor + stride) }

    @Action mutating func rewind() throws {
        try #when(cursor > 0)
        cursor = cursor - 1
    }
}

/// Key updates on dictionaries whose keys or values are not `Int`.
@TLAModel
struct InPlaceDictionarySteps {
    private(set) var flags: [Bool: Int] = [false: 0, true: 0]
    private(set) var rows: [Int: Bool] = [0: false, 1: false, 2: false]
    private(set) var cursor: Int = #anyOf(0...2)
    private(set) var stride: Int = #anyOf(Set<Int>([1, 2]))

    @Action mutating func mark() throws {
        try #when(cursor < 5)
        flags[cursor > 2] = cursor
        cursor = cursor + 1
    }

    @Action mutating func markSum() { flags[cursor > 1] = cursor + stride }

    // The key is absent once the cursor passes 2, so the write adds it.
    @Action mutating func toggle() { rows[cursor] = cursor > 0 }

    @Action mutating func probe() { rows[cursor] = cursor + stride > 3 }

    @Action mutating func rewind() throws {
        try #when(cursor > 0)
        cursor = cursor - 1
    }
}

/// Two collection writes in one step, with a scalar write beside them.
@TLAModel
struct InPlacePairedSteps {
    private(set) var members: Set<Int> = []
    private(set) var counts: [Int: Int] = [0: 0, 1: 0, 2: 0]
    private(set) var log: [Int] = [0]
    private(set) var cursor: Int = #anyOf(0...2)
    private(set) var stride: Int = #anyOf(Set<Int>([1, 2]))

    @Action mutating func record() throws {
        try #when(cursor < 6)
        members.insert(cursor)
        counts[cursor] = cursor + 1
        cursor = cursor + 1
    }

    @Action mutating func retire() throws {
        try #when(members.contains(cursor))
        members.remove(cursor)
        log.append(cursor)
    }

    @Action mutating func recordSum() {
        members.insert(cursor + stride)
        counts[cursor] = cursor * stride
    }

    @Action mutating func rewind() throws {
        try #when(cursor > 0)
        cursor = cursor - 1
    }
}

/// Steps whose operands come from the action's payload.
@TLAModel
struct InPlacePayloadSteps {
    private(set) var members: Set<Int> = []
    private(set) var counts: [Int: Int] = [0: 0, 1: 0]
    private(set) var stride: Int = #anyOf(Set<Int>([1, 2]))

    @Action mutating func put(@In(0...3) value: Int) { members.insert(value) }

    @Action mutating func take(@In(0...3) value: Int) throws {
        try #when(members.contains(value))
        members.remove(value)
    }

    // Key 2 is in the action's domain and absent from the dictionary, so the write adds it.
    @Action mutating func tally(@In(0...2) key: Int, @In(Set<Int>([1, 2])) amount: Int) { counts[key] = amount }

    @Action mutating func putSum(@In(0...3) value: Int) { members.insert(stride + value) }
}

/// Element writes on an array of three values. `cursor` and `partner` stay inside the array.
@TLAModel
struct InPlaceArraySteps {
    private(set) var row: [Int] = [5, 3, 8]
    private(set) var cursor: Int = #anyOf(0...2)
    private(set) var partner: Int = 2
    private(set) var stride: Int = #anyOf(Set<Int>([1, 2]))

    @Action mutating func replace() { row[cursor] = cursor * 10 }

    @Action mutating func replaceSum() { row[cursor] = cursor + stride }

    @Action mutating func copyNext() throws {
        try #when(cursor + 1 < row.count)
        row[cursor] = row[cursor + 1]
    }

    @Action mutating func swap() { row.swapAt(cursor, partner) }

    @Action mutating func swapSum() throws {
        try #when(cursor + stride < row.count)
        row.swapAt(partner, cursor + stride)
    }

    // A write under a condition.
    @Action mutating func replaceOrSwap() {
        if partner < 2 {
            row[cursor] = partner + 20
        } else {
            row.swapAt(cursor, partner)
        }
    }

    @Action mutating func advance() throws {
        try #when(cursor < 2)
        cursor = cursor + 1
    }

    @Action mutating func rewind() throws {
        try #when(cursor > 0)
        cursor = cursor - 1
    }

    @Action mutating func follow() { partner = cursor }
}
