// Words that take or give positions, ends and extremes: `min`, `max`, `abs`, `indices`,
// `insert(_:at:)`, `remove(at:)`, `removeLast`, the `Array(...)` views, and taking a key out.
@TLAModel struct Shelf {
    static let books: Set<Int> = Set(1...3)

    private(set) var row: [Int] = []
    private(set) var lent: [Int: Int] = [:]
    private(set) var marked: Set<Int> = []

    var onShelf: Set<Int> { Set(row) }
    var newest: Int? { onShelf.max() }
    var spread: Int { row.isEmpty ? 0 : abs(row.min()! - row.max()!) }
    var mirror: [Int] { Array(row.reversed()) }

    @Action mutating func shelve(@In(Self.books) book: Int, @In(0...2) position: Int) throws {
        try #when(!row.contains(book) && lent[book] == nil && position <= row.count)
        row.insert(book, at: position)
        marked = marked.symmetricDifference([book])
    }

    @Action mutating func lend(@In(row.indices) position: Int, @In(1...2) reader: Int) throws {
        lent[row[position]] = reader
        row.remove(at: position)
    }

    @Action mutating func giveBack(@In(lent.keys) book: Int) throws {
        lent[book] = nil
        row = Array(row.prefix(1)) + [book] + Array(row.suffix(max(row.count - 1, 0)))
    }

    @Action mutating func forget(@In(Self.books) book: Int) throws {
        lent.removeValue(forKey: book)
    }

    @Action mutating func trim() throws {
        try #when(!row.isEmpty)
        row.removeLast()
    }

    @Action mutating func turn() throws {
        try #when(row.count >= 2 && row.last! < row.first!)
        row = [row.last!] + Array(row.dropLast())
    }

    @Invariant var noBookTwice: Bool { onShelf.count == row.count && onShelf.isDisjoint(with: lent.keys) }
    @Invariant var endsAreWithinExtremes: Bool {
        row.isEmpty || min(row.first!, row.last!) >= row.min()! && max(row.first!, row.last!) <= newest!
    }
    @Invariant var mirrorIsTheRowBackwards: Bool {
        mirror.count == row.count && row.indices.allSatisfy { mirror[$0] == row[row.count - 1 - $0] }
    }
    @Invariant var spreadIsSmall: Bool { spread <= 2 && marked.isSubset(of: Self.books) }
}

// `remove(at:)` past the end stops a Swift program.
@TLAModel struct ShelfUnguarded {
    private(set) var row: [Int] = [1]

    @Action mutating func take(@In(0...1) position: Int) throws {
        row.remove(at: position)
    }
}
