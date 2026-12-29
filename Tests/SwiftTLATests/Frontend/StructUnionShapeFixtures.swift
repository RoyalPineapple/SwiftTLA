import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AliasedUnionActionDomain {
    enum Token: CaseIterable { case reference }
    struct Label: Hashable { let value: String }
    typealias Entry = OneOf<Token, Label>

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
    struct Label: Hashable { let value: String }
    typealias Tag = OneOf<Token, Label>

    struct Participant: Hashable {
        let tag: Tag
    }

    let useString: Bool
    private(set) var participants: [Int: Participant]

    init(useString: Bool) {
        self.useString = useString
        participants = #anyOf(Dictionary.all(from: [1], to: Self.starts(useString)))
    }

    static func tag(_ useString: Bool) -> Tag {
        useString ? Tag.second(Label(value: "reference")) : Tag.first(Token.reference)
    }

    static func starts(_ useString: Bool) -> Set<Participant> {
        Set(Set([useString]).map { choice in Participant(tag: tag(choice)) })
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try #when(true)
    }
}

@TLAModel
struct NestedUnionSequenceAssignment {
    enum Token: CaseIterable { case reference }
    struct Key: Hashable { let value: Int }
    typealias Entry = OneOf<Key, Token>
    struct List: Hashable { let entries: [Entry] }
    typealias Arguments = OneOf<List, Token>

    private(set) var arguments: Arguments = Arguments.second(Token.reference)

    @TLAName("Insert") @Action mutating func insert(@In(1...2) key: Int, token: Token) {
        arguments = Arguments.first(List(entries: [Entry.first(Key(value: key)), Entry.second(token)]))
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
        try #when(Self.canRead(entry))
        entry = Entry.second(Empty(missing: true))
    }

    @TLAName("Reset") @Action mutating func reset() throws {
        try #when(entry.secondValue != nil && entry.firstValue == nil)
        entry = Entry.first(Number(value: 3))
    }
}

@TLAModel
struct AnnotatedVertexSet {
    enum Member: CaseIterable { case a, b }
    struct Index: Hashable { let value: Int }
    typealias Coordinate = OneOf<Member, Index>
    typealias Vertex = [Coordinate]

    static func vertex(_ member: Member) -> Vertex { [Coordinate.first(member), Coordinate.second(Index(value: 1))] }
    private(set) var vertices: Set<Vertex> = []

    @TLAName("Insert") @Action mutating func insert(member: Member) {
        let vertex: Vertex = Self.vertex(member)
        vertices.insert(vertex)
    }
}
