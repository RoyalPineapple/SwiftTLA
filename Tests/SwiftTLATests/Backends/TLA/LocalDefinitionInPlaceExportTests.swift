import SwiftTLAExport
import Testing

/// The checked exporter lifts local functions and passes each captured parameter explicitly.
struct LocalDefinitionInPlaceExportTests {
    private func export(_ helper: String, assigning value: String) throws -> String {
        try checkedModel(source: """
            @TLAModel struct LocalDefinitions {
                private(set) var count = 0
                \(helper)
                @Action mutating func advance() { count = \(value) }
            }
            """, declaration: "LocalDefinitions").exported().tla
    }

    @Test("a local operator receives its enclosing definition’s parameter")
    func capturedParameter() throws {
        let source = try export("""
            private func AtLeast(_ minimum: Int) -> Int {
                func Raise(_ n: Int) -> Int { n < minimum ? minimum : n }
                return Raise(2)
            }
            """, assigning: "AtLeast(count)")
        #expect(source.contains("\nAtLeast_Raise(n, minimum) == IF n < minimum THEN minimum ELSE n\n"))
        #expect(source.contains("\nAtLeast(minimum) == AtLeast_Raise(2, minimum)\n"))
        #expect(source.contains("\nadvance == count' = AtLeast(count)\n"))
    }

    @Test("two local operators in one definition have distinct bodies")
    func severalLocals() throws {
        let source = try export("""
            private func Both(_ base: Int) -> Int {
                func Up(_ n: Int) -> Int { n + base }
                func Down(_ m: Int) -> Int { m - 1 }
                return Up(1) + Down(2)
            }
            """, assigning: "Both(count)")
        #expect(source.contains("\nBoth_Up(n, base) == n + base\n"))
        #expect(source.contains("\nBoth_Down(m, base) == m - 1\n"))
        #expect(source.contains("\nBoth(base) == Both_Up(1, base) + Both_Down(2, base)\n"))
    }

    @Test("nested locals pass the outer value through the middle definition")
    func nestedLocals() throws {
        let source = try export("""
            private func Outer(_ x: Int) -> Int {
                func Middle(_ y: Int) -> Int {
                    func Inner(_ z: Int) -> Int { z + x }
                    return Inner(y)
                }
                return Middle(3)
            }
            """, assigning: "Outer(count)")
        #expect(source.contains("\nOuter_Middle_Inner(z, y, x) == z + x\n"))
        #expect(source.contains("\nOuter_Middle(y, x) == Outer_Middle_Inner(y, y, x)\n"))
        #expect(source.contains("\nOuter(x) == Outer_Middle(3, x)\n"))
    }

    @Test("a self-recursive local captures the floor unchanged at every call")
    func recursiveLocal() throws {
        let source = try export("""
            private func Start(_ floor: Int) -> Int {
                func Down(_ number: Int) -> Int { number == 0 ? floor : Down(number - 1) }
                return Down(4)
            }
            """, assigning: "Start(count)")
        #expect(source.contains("\nRECURSIVE Start_Down(_, _)\n"))
        #expect(source.contains("\nStart_Down(number, floor) == IF number = 0 THEN floor ELSE "
            + "IF number > 0 THEN Start_Down(number - 1, floor) ELSE Assert(FALSE, \"No progress in Start_Down\")\n"))
        #expect(source.contains("\nStart(floor) == Start_Down(4, floor)\n"))
    }

    @Test("mutually recursive locals use each other’s qualified names")
    func mutuallyRecursiveLocals() throws {
        let source = try export("""
            private func Parity(_ unused: Int) -> Int {
                func Even(_ n: Int) -> Bool { n == 0 ? true : Odd(n - 1) }
                func Odd(_ m: Int) -> Bool { m == 0 ? false : Even(m - 1) }
                return Even(4) ? 1 : 0
            }
            """, assigning: "Parity(count)")
        #expect(source.contains("Parity_Even(_, _)"))
        #expect(source.contains("Parity_Odd(_, _)"))
        #expect(source.contains("\nParity_Even(n, unused) == IF n = 0 THEN TRUE ELSE "))
        #expect(source.contains("Parity_Odd(n - 1, unused)"))
        #expect(source.contains("\nParity_Odd(m, unused) == IF m = 0 THEN FALSE ELSE "))
        #expect(source.contains("Parity_Even(m - 1, unused)"))
        #expect(source.contains("\nParity(unused) == IF Parity_Even(4, unused) THEN 1 ELSE 0\n"))
    }

    @Test("a local operator captures the value supplied by an inner quantifier")
    func capturesInnerBinder() throws {
        let source = try export("""
            private func AnyAbove(_ x: Int) -> Bool {
                func Above(_ y: Int) -> Bool {
                    func Plus(_ n: Int) -> Int { n + y }
                    return x < Plus(1)
                }
                return Set([1, 2]).contains { y in Above(y) }
            }
            """, assigning: "AnyAbove(count) ? 1 : 0")
        #expect(source.contains("\nAnyAbove_Above_Plus(n, y, x) == n + y\n"))
        #expect(source.contains("\nAnyAbove_Above(y, x) == x < AnyAbove_Above_Plus(1, y, x)\n"))
        #expect(source.contains("\nAnyAbove(x) == \\E y \\in {1, 2} : AnyAbove_Above(y, x)\n"))
    }

    @Test("a local declared in an action reads the current state")
    func actionLocal() throws {
        let source = try checkedModel(source: """
            @TLAModel struct Root {
                private(set) var count = 0
                @Action mutating func advance() {
                    func ChooseCount(_ number: Int) -> Int { number < count ? count : number }
                    count = ChooseCount(41)
                }
            }
            """, declaration: "Root").exported().tla
        #expect(source.contains("\nadvance_ChooseCount(number) == IF number < count THEN count ELSE number\n"))
        #expect(source.contains("\nadvance == count' = advance_ChooseCount(41)\n"))
    }

    @Test("a definition called from two places exports its local once")
    func sharedDefinition() throws {
        let source = try export("""
            private func Outer(_ x: Int) -> Int {
                func AtLeastTwo(_ n: Int) -> Int { n < 2 ? 2 : n }
                return AtLeastTwo(x)
            }
            """, assigning: "Outer(count) < Outer(3) ? 1 : 0")
        #expect(source.split(separator: "\n").filter { $0.hasPrefix("Outer_AtLeastTwo(") }
            == ["Outer_AtLeastTwo(n, x) == IF n < 2 THEN 2 ELSE n"])
        #expect(source.contains("\nOuter(x) == Outer_AtLeastTwo(x, x)\n"))
        #expect(source.contains("\nadvance == count' = (IF Outer(count) < Outer(3) THEN 1 ELSE 0)\n"))
    }
}
