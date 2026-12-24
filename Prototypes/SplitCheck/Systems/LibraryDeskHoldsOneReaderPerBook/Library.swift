import SwiftTLA
import SwiftTLAMacros
import SplitShared

// A lending desk and the catalogue it asks: two readers, two books with one copy each, doors that hold two messages
// (with one, a loan waiting in the outbox can switch off serveHold and starve a hold). The desk never sees the copies:
// it hears `lend` or `onHold`, and a hold is served later, when a copy comes back.

/// The catalogue. It counts copies on the shelf and keeps a queue of holds, served in order.
@TLAModel
struct Catalogue {
    @Outputs
    enum Reply: Hashable, Sendable {
        case lend(reader: Reader, book: Book)
        case onHold(reader: Reader, book: Book)
    }

    struct Hold: Hashable, Sendable, FormalCollectionElement {
        let reader: Reader
        let book: Book
    }

    private(set) var copies: TotalMap<Book, Int> = TotalMap(repeating: 1)
    private(set) var holds: [Hold] = []

    @Action mutating func request(reader: Reader, book: Book) throws {
        try #when(!holds.contains { hold in hold.reader == reader })
        if copies[book] > 0 && !(holds.contains { hold in hold.book == book }) {
            copies[book] -= 1
            outputs.lend(reader: reader, book: book)
        } else {
            holds.append(Hold(reader: reader, book: book))
            outputs.onHold(reader: reader, book: book)
        }
    }

    @Action mutating func giveBack(book: Book) throws {
        try #when(copies[book] < 1)
        copies[book] += 1
    }

    @Process private static func shelve() async throws {
        while true {
            try await serveHold()
        }
    }

    @Step private mutating func serveHold() throws {
        try #when(!holds.isEmpty && copies[holds[0].book] > 0)
        let hold = holds[0]
        copies[hold.book] -= 1
        holds.remove(at: 0)
        outputs.lend(reader: hold.reader, book: hold.book)
    }

    @Invariant var copiesStayInRange: Bool {
        Book.allCases.allSatisfy { book in copies[book] >= 0 && copies[book] <= 1 }
    }
}

@TLAModel
struct Desk {
    @Outputs
    enum Output: Hashable, Sendable {
        case handedOver(reader: Reader, book: Book)
        case pleaseWait(reader: Reader, book: Book)
    }

    enum Phase: String, CaseIterable, Hashable, Sendable {
        case idle, asking, onHold, reading
    }

    @Linked(capacity: 2) var catalogue = Catalogue()

    private(set) var phase: TotalMap<Reader, Phase> = TotalMap(repeating: .idle)
    private(set) var wants: TotalMap<Reader, Book> = TotalMap(repeating: .atlas)
    private(set) var mixUp = false

    @Action mutating func ask(_ reader: Reader, book: Book) throws {
        try #when(phase[reader] == .idle)
        phase[reader] = .asking
        wants[reader] = book
        try $catalogue.send(.request(reader: reader, book: book))
    }

    @Fair(.each) @Action mutating func giveBack(_ reader: Reader) throws {
        try #when(phase[reader] == .reading)
        phase[reader] = .idle
        try $catalogue.send(.giveBack(book: wants[reader]))
    }

    @Outputs(of: \Self.$catalogue)
    private mutating func catalogueSaid(_ reply: Catalogue.Reply) {
        switch reply {
        case .lend(let reader, let book):
            if (phase[reader] != .asking && phase[reader] != .onHold) || wants[reader] != book {
                mixUp = true
            }
            phase[reader] = .reading
            outputs.handedOver(reader: reader, book: book)
        case .onHold(let reader, let book):
            if phase[reader] != .asking || wants[reader] != book {
                mixUp = true
            }
            phase[reader] = .onHold
            outputs.pleaseWait(reader: reader, book: book)
        }
    }

    /// Each book has one copy, so at most one reader is reading it.
    @Invariant var oneReaderPerBook: Bool {
        Book.allCases.allSatisfy { book in
            Reader.allCases.filter { reader in phase[reader] == .reading && wants[reader] == book }.count <= 1
        }
    }

    @Invariant var noMixUps: Bool {
        !mixUp
    }

    @AlwaysEventually var everyReaderGetsABook: TotalMap<Reader, Bool> {
        TotalMap { reader in phase[reader] != .asking && phase[reader] != .onHold }
    }
}
