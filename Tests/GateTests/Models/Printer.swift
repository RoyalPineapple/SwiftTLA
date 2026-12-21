// Collection operations: ranges, subsets, arrays as queues, map, and the statements that change
// a set or an array in place.
@TLAModel struct Printer {
    enum Paper: CaseIterable {
        case plain
        @TLAName("Glossy") case glossy
    }

    static let jobs: Set<Int> = Set(1..<4)

    private(set) var queue: [Int] = []
    private(set) var done: Set<Int> = []
    private(set) var tray: [Paper] = [.plain, .glossy]

    var waiting: Set<Int> { Set(queue) }
    var doubled: Set<Int> { Set(done.map { $0 * 2 }) }
    var lengths: [Int] { queue.map { job in job + queue.count } }

    @Action mutating func submit(@In(Self.jobs) job: Int) throws {
        try #when(!queue.contains(job) && !done.contains(job))
        try #when(queue.isEmpty || queue.last! < job)
        queue.append(job)
    }

    @Action mutating func print() throws {
        try #when(queue.first != nil)
        done.insert(queue.first!)
        queue.removeFirst()
        tray = Array(tray.dropFirst()) + [.plain]
    }

    @Action mutating func recall(@In(done) job: Int) throws {
        done.remove(job)
        done.formUnion(waiting.intersection([job]))
    }

    @Invariant var jobsAreKnown: Bool { waiting.union(done).isSubset(of: Self.jobs) && done.isDisjoint(with: waiting) }
    @Invariant var queueIsInOrder: Bool { (0..<queue.count).allSatisfy { $0 == 0 || queue[$0 - 1] < queue[$0] } }
    @Invariant var doubledAreEven: Bool { doubled.allSatisfy { $0 % 2 == 0 } && lengths.count == queue.count }
    @Invariant var trayIsFull: Bool { tray.count == 2 && tray.last! == .plain || done.isEmpty && Self.jobs.isSuperset(of: waiting) }
}

// `removeFirst()` on an empty array stops a Swift program.
@TLAModel struct PrinterUnguarded {
    private(set) var queue: [Int] = [1]

    @Action mutating func print() throws {
        queue.removeFirst()
    }
}
