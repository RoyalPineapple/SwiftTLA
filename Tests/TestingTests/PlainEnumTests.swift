import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// A lamp whose colour is a plain enum: no `CaseIterable`, no raw type.
@TLAModel
struct PlainEnumLamp {
    enum Color { case red, green, blue }
    private(set) var color: Color = .red
    private(set) var seen: TotalMap<Color, Bool> = TotalMap(repeating: false)

    @Action mutating func paint(next: Color) throws {
        try #when(next != color)
        color = next
        seen[next] = true
    }

    @Invariant var neverAllSeen: Bool { !(seen[.red] && seen[.green] && seen[.blue]) }
}

@Suite("A plain enum in state needs no CaseIterable")
struct PlainEnumTests {
    @Test("the check paints every colour in three steps")
    func checked() async throws {
        let report = try await #check(PlainEnumLamp.self, failing: \.neverAllSeen)
        #expect(report.outcome == .violated("neverAllSeen"))
        // Red is seen once the lamp leaves it and comes back, so the shortest way is three paints.
        #expect(report.trace?.steps.count == 4)
    }

    @Test("the app paints with the same enum")
    func runs() throws {
        var lamp = try PlainEnumLamp.Machine.makeMachine()
        try lamp.send(.paint(next: .green))
        #expect(lamp.state.color == .green)
        #expect(PlainEnumLamp.Color.allCases == [.red, .green, .blue])
    }
}
