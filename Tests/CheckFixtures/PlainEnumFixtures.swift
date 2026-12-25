import SwiftTLA
import SwiftTLAMacros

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
