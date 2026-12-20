import Testing
import SwiftTLA

/// A model's string is a Swift `String`: canonically equivalent spellings are one value in Swift, in the formal
/// value, and in the generated machine.
@Suite("Canonical string identity")
struct CanonicalStringIdentityTests {
    private typealias Model = CanonicalStringIdentityModel
    private static let composed = "\u{e9}"
    private static let decomposed = "e\u{301}"

    private static func hashValue<T>(_ value: T, _ feed: (T, inout Hasher) -> Void) -> Int {
        var hasher = Hasher()
        feed(value, &hasher)
        return hasher.finalize()
    }

    @Test("Composed and decomposed spellings are one string, one hash and one formal value")
    func oneValue() {
        let composed = Self.composed, decomposed = Self.decomposed
        #expect(!composed.utf8.elementsEqual(decomposed.utf8))
        #expect(composed == decomposed)
        #expect(composed.hashValue == decomposed.hashValue)
        #expect(composed.tlaValue == decomposed.tlaValue)
        #expect(composed.tlaValue == .string("\u{e9}"))
        #expect(String._formallyEqual(composed, decomposed))
        #expect(Self.hashValue(composed, String._formalHash) == Self.hashValue(decomposed, String._formalHash))
        // A string hashes formally as its formal value does.
        #expect(Self.hashValue(decomposed, String._formalHash) == Self.hashValue(composed.tlaValue, _FormalHash.combine))
    }

    @Test("Adding either spelling to the model's set reaches no new state")
    func oneState() throws {
        let initial = try Model.Machine.makeMachine()
        #expect(initial.state.names.count == 1)
        let successors = try initial.successors()
        #expect(!successors.isEmpty)
        for (_, successor) in successors {
            #expect(successor.state == initial.state)
            #expect(successor.state.hashValue == initial.state.hashValue)
            #expect(try successor.violatedInvariants(atLevel: 1).isEmpty)
        }
    }

    @Test("A state written with the decomposed spelling is the machine's state, and exports the composed bytes")
    func decomposedState() throws {
        let initial = try Model.Machine.makeMachine()
        let decomposed = Model.State(names: [Self.decomposed], last: Self.decomposed)
        #expect(decomposed == initial.state)
        let machine = try Model.Machine.makeMachine(decomposed)
        #expect(machine.snapshot == initial.snapshot)
        let token = try #require(TLAStateProjection.Token(validating: "last"))
        guard case .string(let exported) = try machine.formalProjection(of: machine.snapshot).value(for: token) else {
            Issue.record("Expected a formal string")
            return
        }
        #expect(exported.utf8.elementsEqual(Self.composed.utf8))
    }
}
