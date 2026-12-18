import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AliasedUnionActionDomain {
    enum Token: CaseIterable { case reference }
    typealias Entry = OneOf<Token, String>

    private(set) var pending: Set<Entry> = []
    var tokens: Set<Entry> { Set(Set(Token.allCases).map { token in Entry.first(token) }) }
    var candidates: Set<Entry> { Set(tokens.map { entry in entry }) }

    @TLAName("Insert") @Action mutating func insert(@In(\Self.candidates) entry: Entry) {
        pending.insert(entry)
    }
}

@TLAModel
struct UnionResultInitialization {
    enum Token: CaseIterable { case reference }
    typealias Tag = OneOf<Token, String>

    struct Participant: Hashable {
        let tag: Tag
    }

    let useString: Bool
    private(set) var participants: [Int: Participant]

    init(useString: Bool) {
        self.useString = useString
        participants = anyOf(Dictionary.all(from: [1], to: Self.starts(useString)))
    }

    static func tag(_ useString: Bool) -> Tag {
        useString ? Tag.second("reference") : Tag.first(Token.reference)
    }

    static func starts(_ useString: Bool) -> Set<Participant> {
        Set(Set([useString]).map { choice in Participant(tag: tag(choice)) })
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try require(true)
    }
}

@TLAModel
struct NestedUnionSequenceAssignment {
    enum Token: CaseIterable { case reference }
    typealias Entry = OneOf<Int, Token>
    typealias Arguments = OneOf<[Entry], Token>

    private(set) var arguments: Arguments = Arguments.second(Token.reference)

    @TLAName("Insert") @Action mutating func insert(@In(1...2) key: Int, token: Token) {
        arguments = Arguments.first([Entry.first(key), Entry.second(token)])
    }
}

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
        try require(Self.canRead(entry))
        entry = Entry.second(Empty(missing: true))
    }

    @TLAName("Reset") @Action mutating func reset() throws {
        try require(entry.secondValue != nil && entry.firstValue == nil)
        entry = Entry.first(Number(value: 3))
    }
}

@TLAModel
struct AnnotatedVertexSet {
    enum Member: CaseIterable { case a, b }
    typealias Coordinate = OneOf<Member, Int>
    typealias Vertex = [Coordinate]

    private(set) var vertices: Set<Vertex> = []

    @TLAName("Insert") @Action mutating func insert(member: Member) {
        let vertex: Vertex = [Coordinate.first(member), Coordinate.second(1)]
        vertices.insert(vertex)
    }
}
