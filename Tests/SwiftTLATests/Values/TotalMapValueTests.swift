import Testing
@testable import SwiftTLA

private enum Light: CaseIterable, Hashable {
    case red, green
}

@Suite("A total map keeps the keys it was made with")
struct TotalMapValueTests {
    @Test("Every initializer gives each key a value, and the key set is the one given")
    func initializers() {
        let computed = TotalMap(keys: [1, 2, 3]) { $0 * 10 }
        #expect(computed.keys == [1, 2, 3])
        #expect(computed[2] == 20)
        #expect(computed.count == 3)

        let repeated = TotalMap(keys: 1...2, repeating: "x")
        #expect(repeated.keys == [1, 2])
        #expect(repeated[1] == "x" && repeated[2] == "x")

        let everyCase = TotalMap<Light, Int> { $0 == .red ? 1 : 2 }
        #expect(everyCase.keys == Set(Light.allCases))
        #expect(everyCase[.red] == 1 && everyCase[.green] == 2)

        let sameForEveryCase = TotalMap<Light, Bool>(repeating: true)
        #expect(sameForEveryCase.keys == Set(Light.allCases))
        #expect(sameForEveryCase.values == [true, true])

        // A repeated key is one key.
        #expect(TotalMap(keys: [1, 1, 2], repeating: 0).count == 2)
    }

    @Test("Writing a key changes only that key, and nested maps write in place")
    func writes() {
        var counts = TotalMap(keys: 1...3, repeating: 0)
        counts[2] = 5
        counts[3] += 1
        #expect(counts[1] == 0 && counts[2] == 5 && counts[3] == 1)
        #expect(counts.keys == [1, 2, 3])

        var seen = TotalMap<Int, Set<Int>>(keys: 1...2) { _ in [] }
        seen[1].insert(7)
        #expect(seen[1] == [7] && seen[2].isEmpty)

        var grid = TotalMap(keys: 1...2) { _ in TotalMap(keys: 1...2, repeating: 0) }
        grid[2][1] = 4
        #expect(grid[2][1] == 4 && grid[1][1] == 0 && grid[2][2] == 0)

        let doubled = counts.mapValues { $0 * 2 }
        #expect(doubled.keys == counts.keys && doubled[2] == 10)
    }

    @Test("Two maps with the same entries are equal, hash equally and have the dictionary's formal value")
    func identity() {
        let built = TotalMap(keys: [1, 2]) { $0 + 1 }
        var written = TotalMap(keys: [2, 1], repeating: 0)
        written[1] = 2
        written[2] = 3
        #expect(built == written)
        #expect(built.hashValue == written.hashValue)
        #expect(built != TotalMap(keys: [1, 2], repeating: 2))
        #expect(built.tlaValue == [1: 2, 2: 3].tlaValue)
        #expect(built.tlaValue == .function([.int(1): .int(2), .int(2): .int(3)]))
        #expect(TotalMap<Int, Int>(formalValue: built.tlaValue) == built)
        #expect(TotalMap<Int, Int>(formalValue: .int(1)) == nil)
    }

    @Test("all(from:to:) is every total map from the keys to the values, as Dictionary.all(from:to:) is")
    func everyMap() {
        let maps = TotalMap<Int, Bool>.all(from: 1...3, to: [true, false])
        #expect(maps.count == 8)
        #expect(maps.allSatisfy { $0.keys == [1, 2, 3] })
        #expect(Set(maps.map(\.tlaValue)) == Set(Dictionary<Int, Bool>.all(from: 1...3, to: [true, false]).map(\.tlaValue)))
        #expect(TotalMap<Int, Bool>.all(from: [Int](), to: [true]).count == 1)
        #expect(TotalMap<Int, Bool>.all(from: [1], to: [Bool]()).isEmpty)
    }

    /// The generated machine computes with a Swift dictionary where the author stores a total map, and converts
    /// between the two on every step. The conversion must hand over the same storage, not rebuild it through the
    /// formal value: a rebuilt dictionary has new storage.
    @Test("Converting between a total map and the machine's dictionary keeps the same storage")
    func projectionKeepsStorage() throws {
        func storage(_ dictionary: [Int: Int]) -> [UInt8] { withUnsafeBytes(of: dictionary) { Array($0) } }
        let entries = [1: 10, 2: 20, 3: 30]
        let map = TotalMap(entries)
        let dictionary = try SwiftTLA._nativeCheckedProjection(map) as [Int: Int]
        #expect(dictionary == entries)
        #expect(storage(dictionary) == storage(entries))
        let back = try SwiftTLA._nativeCheckedProjection(dictionary) as TotalMap<Int, Int>
        #expect(back == map)
        #expect(storage(try SwiftTLA._nativeCheckedProjection(back) as [Int: Int]) == storage(entries))
        let maps = try SwiftTLA._nativeCheckedProjection([map, back]) as [[Int: Int]]
        #expect(maps.map(storage) == [storage(entries), storage(entries)])
        #expect(try SwiftTLA._nativeCheckedProjection(maps) as [TotalMap<Int, Int>] == [map, map])
    }

    @Test("Converting a total map refuses two Swift keys with one formal value, as the general conversion does")
    func projectionRefusesSourceIssue() {
        let entries: [Mode: Int] = [.on: 1, .alsoOn: 2]
        #expect(entries.sourceIssue != nil)
        #expect(throws: TLAStateProjectionDiagnostic.self) { try SwiftTLA._nativeCheckedProjection(TotalMap(entries)) as [Mode: Int] }
        #expect(throws: TLAStateProjectionDiagnostic.self) { try SwiftTLA._nativeCheckedProjection(entries) as TotalMap<Mode, Int> }
        #expect(throws: TLAStateProjectionDiagnostic.self) { try SwiftTLA._nativeCheckedProjection([TotalMap(entries)]) as [[Mode: Int]] }
        #expect(throws: TLAStateProjectionDiagnostic.self) { try SwiftTLA._nativeCheckedProjection([entries]) as [TotalMap<Mode, Int>] }
    }

    @Test("A rejected map projection leaves identity reflexive and preserves later fields")
    func identitySurvivesRejectedProjection() {
        // This handwritten boundary deliberately supplies a non-injective enum
        // encoding. An ordinary checked declaration cannot use that encoding.
        struct Storage: _HeldFields {
            let map: TotalMap<Mode, Int>
            let setting: Int

            static func _heldFields<Visitor: _HeldFieldVisitor<Self>>(
                into visitor: inout Visitor
            ) throws(Visitor.Failure) {
                try visitor.field(_nativeFormalProjectionToken(validating: "map")!, { $0.map }) { value, sink in
                    let entries: [Mode: Int] = try _nativeCheckedProjection(value)
                    try sink.projected(entries.tlaValue)
                }
                if visitor.finished { return }
                visitor.setting { $0.setting }
            }
        }
        let map = TotalMap<Mode, Int>([.on: 1, .alsoOn: 2])
        let first = Storage(map: map, setting: 1)
        let second = Storage(map: map, setting: 2)
        let key = _HeldKey(first)
        #expect(key == key)
        #expect(Set([key, key, _HeldKey(second), key]).count == 2)
        #expect(throws: TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: [Mode: Int].self))) {
            try _heldFormal(Storage.self, first)
        }
    }

    @Test("Dictionary.all(from:to:) lists each map once, as nested loops over the keys do")
    func everyDictionaryByHand() {
        var expected = Set<[String: Int]>()
        for a in 0...2 { for b in 0...2 { for c in 0...2 { expected.insert(["a": a, "b": b, "c": c]) } } }
        // Repeated keys and values name the same function space.
        let maps = Dictionary<String, Int>.all(from: ["a", "b", "c", "a"], to: [0, 1, 2, 2])
        #expect(maps == expected)
        #expect(maps.count == 27)
        #expect(Dictionary<String, Int>.all(from: [String](), to: [1]) == [[:]])
    }
}
