// Dictionaries: a value for each key, read with `d[k]!`, `d[k]` and `d[k, default:]`.
enum Voter: CaseIterable { case ann, bo, cy }
enum Choice: CaseIterable { case yes, no }

@TLAModel struct Ballot {
    struct Tally: Hashable {
        var count: Int
        var closed: Bool
    }

    static let voters: Set<Voter> = Set(Voter.allCases)

    private(set) var cast: [Voter: Choice] = [:]
    private(set) var tally: [Choice: Tally] = Dictionary(uniqueKeysWithValues: Set(Choice.allCases).map { choice in (choice, Tally(count: 0, closed: false)) })
    private(set) var asked: [Voter: Bool] = [.ann: false, .bo: false, .cy: false]

    var everyoneVoted: Bool { Set(cast.keys) == Self.voters }

    @Action mutating func ask(voter: Voter) throws {
        try #when(!asked[voter]!)
        asked[voter] = true
    }

    @Action mutating func vote(voter: Voter, choice: Choice) throws {
        try #when(asked[voter, default: false] && cast[voter] == nil)
        try #when(!tally[choice]!.closed)
        cast[voter] = choice
        tally[choice]!.count += 1
    }

    @Action mutating func close(choice: Choice) throws {
        try #when(everyoneVoted)
        tally[choice]!.closed = true
    }

    @Invariant var countsMatchTheVotes: Bool {
        Set(Choice.allCases).allSatisfy { choice in tally[choice]!.count == cast.keys.filter { cast[$0]! == choice }.count }
    }
    @Invariant var askedIsForEveryVoter: Bool { Dictionary.all(from: Self.voters, to: [false, true]).contains(asked) }
}

// Reading a key that was never set: Swift stops the program at `seen[voter]!`.
@TLAModel struct BallotUnguarded {
    private(set) var seen: [Voter: Bool] = [.ann: true]

    @Action mutating func look(voter: Voter) throws {
        try #when(seen[voter]!)
        seen[voter] = false
    }
}
