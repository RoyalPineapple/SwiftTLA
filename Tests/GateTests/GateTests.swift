import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Swift source in, checked model out, and from there the same TLA+ the export tests pin down.
@Suite struct GateTests {
    static func golden(_ folder: String, _ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TLAExportTests/Goldens/\(folder)/\(name).tla")
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func model(_ source: String) throws -> Model {
        let result = Gate.check(source: source, file: "Model.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func aReachabilityProbeRunsSeparatelyFromSafety() throws {
        let model = try Self.model("""
            @TLAModel struct Example {
                private(set) var a = 0
                @Reachable var r: Bool { a == 1 }
            }
            """)
        let exported = try model.exported()
        let probe = try #require(exported.reachability["r"])
        #expect(probe != exported.configuration)
        #expect(!exported.configuration.contains("INVARIANT r"))
    }

    static let counter = """
        @TLAModel struct Counter {
            static let limit = 5
            private(set) var count = 0

            @Action mutating func add(@In(1...3) amount: Int) throws {
                try #when(count + amount <= Self.limit)
                count += amount
            }

            @Invariant var bounded: Bool { count <= Self.limit }
        }
        """

    @Test func aTLANameMayStartWithADigit() throws {
        let model = try Self.model("""
            @TLAModel struct Example {
                @TLAName("2avSent") private(set) var twoAVSent: Set<Int> = []
                @TLAName("1cSend") @Action mutating func send() throws {
                    try #when(twoAVSent.isEmpty)
                    twoAVSent.insert(1)
                }
                @TLAName("2avBounded") @Invariant var bounded: Bool { twoAVSent.count <= 1 }
            }
            """)
        let tla = try model.exported().tla
        #expect(tla.contains("VARIABLE 2avSent"))
        #expect(tla.contains("1cSend =="))
        #expect(tla.contains("2avBounded =="))
    }

    @Test func aKeywordFieldIsOneNameWithOrWithoutBackticks() throws {
        let model = try Self.model("""
            @TLAModel struct Example {
                struct Packet: Hashable { var `Type`: Int }
                private(set) var sent: Set<Packet> = []
                @Action mutating func send() throws {
                    try #when(sent.isEmpty)
                    sent.insert(Packet(Type: 1))
                }
                @Invariant var typed: Bool { sent.allSatisfy { $0.`Type` == 1 } }
            }
            """)
        let tla = try model.exported().tla
        #expect(tla.contains("Type |-> 1"))
        #expect(!tla.contains("`"))
    }

    @Test func counterSourceBecomesTheGoldenModule() throws {
        #expect(try Self.model(Self.counter).exported().tla == Self.golden("Counter", "Counter"))
    }

    @Test func aConstantReadsTheSameThroughSelfAndTheModelName() throws {
        func module(_ delivery: String) throws -> String {
            try Self.model("""
                @TLAModel struct Inventory {
                    enum Item: CaseIterable { case reuben, blt }
                    static let delivery = 5
                    private(set) var onHand: TotalMap<Item, Int> = TotalMap(repeating: \(delivery))
                    static let values: Set<Int> = [0, 1]
                    private(set) var sold = \(delivery) - 5
                    @Action mutating func sell(_ item: Item) throws { try #when(onHand[item] > 0); onHand[item] -= 1 }
                    @Process private mutating func van() async throws { while true { try await restock() } }
                    @Step private mutating func restock() throws {
                        try #when(onHand[.blt] < \(delivery))
                        onHand[.blt] = \(delivery)
                    }
                    @Invariant var neverOverfull: Bool { onHand.values.allSatisfy { $0 <= \(delivery) } }
                    @Invariant var known: Bool { \(delivery.dropLast(".delivery".count)).values.contains(sold) }
                }
                """).exported().tla
        }
        let exported = try module("Self.delivery")
        #expect(exported.contains("delivery == 5"), "\(exported)")
        #expect(exported.contains("sold = delivery - 5"), "\(exported)")
        #expect(try module("Inventory.delivery") == exported)
    }

    @Test(arguments: ["private(set) var count: Int = 0", "var count: Int { total }"])
    func aConstantAndAPropertyNeedDifferentNames(_ property: String) {
        let result = Gate.check(source: """
            @TLAModel struct Shop {
                static let count = 5
                private(set) var total = 0
                \(property)
                @Action mutating func sell() throws { try #when(total < Self.count); total += 1 }
            }
            """, file: "Shop.swift")
        #expect(result.diagnostics.map(\.message)
            == ["`count` is also the name of a static property of this model. Give them different names."])
    }

    @Test func aModelFunctionIsCalledThroughSelf() {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var count = 0
                private static func next(_ value: Int) -> Int { value + 1 }
                @Action mutating func add() throws { try #when(count < 3); count = Counter.next(count) }
            }
            """, file: "Counter.swift")
        #expect(result.diagnostics.map(\.message) == ["Call the model's own functions through `Self`, as `Self.name(...)`."])
    }

    @Test func aNestedEnumMayShareTheModelsName() throws {
        let model = try Self.model("""
            @TLAModel struct Light {
                enum Light: CaseIterable { case red, green }
                private(set) var now: Light = Light.red
                @Action mutating func change() { now = Light.green }
            }
            """)
        #expect(try model.exported().tla.contains("green"))
    }

    @Test func aKnownGuardSurvivesOnlyImmutableArgumentBindings() throws {
        let source = """
            @TLAModel struct Guarded {
                private(set) var ready = true
                private(set) var value = false
                @Action mutating func record() throws {
                    value = true
                    if ready {
                        let argument = value
                        try #when(ready)
                        value = argument
                    }
                }
            }
            """
        let owner = """

            @TLAModel struct Owner {
                @Owned private(set) var worker = Guarded()
                @Action mutating func record() throws { try worker.record() }
            }
            """
        let accepted = Gate.check(source: source + owner, file: "Guarded.swift")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        #expect(accepted.models.contains { $0.name.swift == "Owner" })
        for change in ["ready = false", "try #when(value)"] {
            let mutant = source.replacingOccurrences(of: "try #when(ready)", with: change + "\ntry #when(ready)")
            // Now the guard can say no after `value = true`: a compile error in the model and in its owner.
            #expect(Gate.check(source: mutant, file: "Guarded.swift").diagnostics.contains { $0.message.hasPrefix("`try #when`") })
            let result = Gate.check(source: mutant + owner, file: "Guarded.swift")
            #expect(!result.models.contains { $0.name.swift == "Owner" })
        }
    }

    @Test func aLaterStatementSeesAnEarlierAssignment() throws {
        let source = """
            @TLAModel struct Counter {
                static let limit = 5
                private(set) var count = 0
                private(set) var steps = 0

                @Action mutating func add(@In(1...3) amount: Int) throws {
                    try #when(count + amount <= Self.limit)
                    count += amount
                    if count == Self.limit { steps = 0 } else { steps += 1 }
                }

                @Action @Fair mutating func reset() throws {
                    try #when(count == Self.limit)
                    count = 0
                }

                @Invariant var bounded: Bool { count <= Self.limit }
            }
            """
        #expect(try Self.model(source).exported().tla == Self.golden("CounterWithSteps", "Counter"))
    }

    @Test func divisionSourceBecomesTheGoldenModule() throws {
        let source = """
            @TLAModel struct Divider {
                private(set) var count = 7
                private(set) var last = 0

                @Action mutating func divide(@In(-2...2) by: Int) throws {
                    try #when(by != 0 && count / by > -10)
                    last = count % by
                    count = count / by
                }

                @Invariant var truncates: Bool {
                    -7 / 2 == -3 && (-7 % 2 == -1 && (7 / -2 == -3 && (7 % -2 == 1 && true)))
                }
            }
            """
        #expect(try Self.model(source).exported().tla == Self.golden("Divider", "Divider"))
    }

    @Test func chooseAndOptionalSourceBecomesTheGoldenModule() throws {
        let source = """
            @TLAModel struct Seats {
                private(set) var free: Set<Int> = Set(1...3)
                private(set) var holder: Int?

                @Action mutating func take() throws {
                    try #when(holder == nil)
                    try #when(!free.isEmpty)
                    let pick = #choose(from: free) { seat in free.allSatisfy { other in seat <= other } }
                    holder = pick
                    free = free.subtracting(free.filter { seat in seat == pick })
                }

                @Action mutating func give() throws {
                    try #when(holder != nil)
                    free = free.union((1...3).filter { seat in seat == holder! })
                    holder = nil
                }

                @Invariant var heldSeatIsNotFree: Bool { holder == nil || !free.contains(holder!) }
            }
            """
        let model = try Self.model(source)
        // Two closures use the name `seat`; each gets its own TLA+ name so neither can capture.
        #expect(model.locals.map { $0.name.tla ?? $0.name.swift } == ["seat", "other", "pick", "seat2", "seat3"])
        #expect(try model.exported().tla.contains("LET pick == SwiftMin({seat \\in free : \\A other \\in free : seat <= other}) IN "))
    }

    @Test func ifLetNamesTheValueInsideItsArm() throws {
        let source = """
            @TLAModel struct Slot {
                private(set) var held: Int?
                private(set) var last = 0

                @Action mutating func clear() throws {
                    if let value = held { last = value }
                    held = nil
                }

                @Action mutating func put(@In(1...2) value: Int) throws {
                    try #when(held == nil)
                    held = value
                }
            }
            """
        let exported = try Self.model(source).exported()
        #expect(exported.tla.contains("IF ~held = None THEN LET value == held IN "), "\(exported.tla)")
        // The unwrap sits under its own test, so the trap condition is trivially true but written.
        #expect(exported.tla.contains("clear_defined == ~held = None => held /= None"))
    }

    /// `guard ... else { return }` and `if ... { return }` end the call with nothing changed: the rest is one arm
    /// of a branch whose other arm changes nothing. The call does not say no, so it is not a `#when`.
    @Test func earlyReturnLeavesTheRestAsABranch() throws {
        let source = """
            @TLAModel struct Shelf {
                private(set) var stock = 2
                private(set) var sold = 0
                private(set) var held: Int?

                @Action mutating func sell() {
                    guard stock > 0 else { return }
                    stock -= 1
                    sold += 1
                }

                @Action mutating func restock() {
                    if stock == 2 { return }
                    stock += 1
                }

                @Action mutating func release() {
                    guard let value = held else { return }
                    sold += value
                    held = nil
                }
            }
            """
        let tla = try Self.model(source).exported().tla
        #expect(tla.contains("sell == IF stock > 0 THEN"), "\(tla)")
        #expect(tla.contains("restock == IF stock = 2 THEN UNCHANGED"), "\(tla)")
        #expect(tla.contains("release == IF ~held = None THEN LET value == held IN "), "\(tla)")
    }

    /// An early exit may change state before its `return`: those writes are the other arm.
    @Test func earlyExitRunsItsWritesThenLeaves() throws {
        let source = """
            @TLAModel struct Shelf {
                private(set) var stock = 2
                private(set) var sold = 0
                private(set) var missed = 0

                @Action mutating func sell() {
                    guard stock > 0 else { missed += 1; return }
                    stock -= 1
                    sold += 1
                }

                @Action mutating func restock() {
                    if stock == 2 { missed = 0; return }
                    stock += 1
                }
            }
            """
        let tla = try Self.model(source).exported().tla
        #expect(tla.contains("sell == IF stock > 0 THEN stock' = stock - 1 /\\ sold' = sold + 1 /\\ UNCHANGED missed "
            + "ELSE missed' = missed + 1 /\\ UNCHANGED <<stock, sold>>"), "\(tla)")
        #expect(tla.contains("restock == IF stock = 2 THEN missed' = 0 /\\ UNCHANGED <<stock, sold>> "
            + "ELSE stock' = stock + 1 /\\ UNCHANGED <<sold, missed>>"), "\(tla)")
    }

    /// In a claim, `guard let` names the value for the rest, as `if let` does.
    @Test func guardLetInAClaimNamesTheValue() throws {
        let source = """
            @TLAModel struct Pick {
                private(set) var winner: Int?

                @Action mutating func choose(@In(1...2) value: Int) throws {
                    try #when(winner == nil)
                    winner = value
                }

                @Invariant var small: Bool {
                    guard let winner else { return true }
                    return winner < 3
                }
            }
            """
        let tla = try Self.model(source).exported().tla
        #expect(tla.contains("small == IF ~winner = None THEN LET winner2 == winner IN winner2 < 3 ELSE TRUE"), "\(tla)")
    }

    /// `x = a.removeFirst()` takes the first value, then shortens the array, as Swift does.
    @Test func removeFirstGivesTheValueItTook() throws {
        let source = """
            @TLAModel struct Queue {
                private(set) var waiting = [1, 2]
                private(set) var served: [Int] = []
                private(set) var last = 0

                @Action mutating func serve() throws {
                    try #when(!waiting.isEmpty)
                    served.append(waiting.removeFirst())
                }

                @Action mutating func undo() throws {
                    try #when(!served.isEmpty)
                    last = served.removeLast()
                }
            }
            """
        let tla = try Self.model(source).exported().tla
        #expect(tla.contains("LET taken == waiting[0 + 1] IN waiting' = Tail(waiting) /\\ served' = Append(served, taken)"), "\(tla)")
        #expect(tla.contains("LET taken2 == served[Len(served) - 1 + 1] IN served' = SubSeq(served, 1, Len(served) - 1) /\\ last' = taken2"), "\(tla)")
    }

    /// A computed property or method on a state enum reads as a helper that takes the value as `self`.
    @Test func enumComputedPropertyIsAHelper() throws {
        let source = """
            @TLAModel struct Turns {
                enum Mark: Hashable, Sendable {
                    case x, o
                    var other: Mark { self == .x ? .o : .x }
                    func beats(_ rival: Mark) -> Bool { self == .x && rival == .o }
                }
                private(set) var turn = Mark.x
                private(set) var won = false

                @Action mutating func play() throws {
                    won = turn.beats(turn.other)
                    turn = turn.other
                }
            }
            """
        let tla = try Self.model(source).exported().tla
        #expect(tla.contains("Mark_other(self) == IF self = x THEN o ELSE x"), "\(tla)")
        #expect(tla.contains("Mark_beats(self, rival) =="), "\(tla)")
        #expect(tla.contains("turn' = Mark_other(turn)"), "\(tla)")
    }

    /// An enum member the model never reaches is not read, so code beside the model may use any Swift.
    @Test func unusedEnumMemberIsNotRead() throws {
        let source = """
            @TLAModel struct Picker {
                enum Style: Hashable, Sendable {
                    case plain, bold
                    var other: Style { self == .plain ? .bold : .plain }
                    func render(_ text: String) -> any CustomStringConvertible { text }
                }
                private(set) var style = Style.plain

                @Action mutating func flip() { style = style.other }
            }
            """
        let tla = try Self.model(source).exported().tla
        #expect(tla.contains("style' = Style_other(style)"), "\(tla)")
        #expect(!tla.contains("Style_render"), "\(tla)")
    }

    /// `d[k, default: v] += 1` stores the changed default when `k` is missing, as Swift does.
    @Test func dictionaryDefaultSubscriptChangesInPlace() throws {
        let source = """
            @TLAModel struct Tally {
                private(set) var counts: [Int: Int] = [:]
                private(set) var seen: [Int: Set<Int>] = [:]

                @Action mutating func count(@In(1...2) key: Int) throws {
                    try #when(counts[key, default: 0] < 2)
                    counts[key, default: 0] += 1
                    seen[key, default: []].insert(key)
                }
            }
            """
        let tla = try Self.model(source).exported().tla
        #expect(tla.contains("counts' = key :> (IF key \\in DOMAIN counts THEN counts[key] ELSE 0) + 1 @@ counts"), "\(tla)")
    }

    /// The negative table: one refused construct per row, with the place the message points at.
    @Test(arguments: [
        ("private(set) var total = 0.5", "This kind of expression is not in the subset.", "0.5"),
        ("private(set) var names: (Int, Int) = (1, 2)", "The type `(Int, Int)` is not in the subset.", "(Int, Int)"),
        ("private(set) var twice: Int??", "An optional of an optional is not in the subset.", "Int??"),
        ("private(set) var count: Int", "Give the property its starting value here or in `init`.", "private(set) var count: Int"),
        ("private(set) var a = 0\n    var h: Int { a ^ 1 }", "The operator `^` is not in the subset.", "^"),
        ("private(set) var a = 0\n    @Action mutating func f() { a = b }", "`b` is not a property, parameter or `let` of this model.", "b"),
        ("private(set) var x = 0\n    private(set) var y = 0\n    @Action mutating func f() { if x > 1 { if x == 3 { return }; y += 10 }; y += 1 }",
            "This `return` ends the call from inside a nested block, with statements after that block. "
                + "Write it as `guard condition else { return }` at the top of the body.",
            "return"),
        ("private(set) var a = 0\n    @Action mutating func f(n: Int) { a = n }", "Say which values `n` can take with `@In(...)`.", "n: Int"),
        ("private(set) var a = 0\n    @Action mutating func f() throws { a = 1; throw CancellationError() }",
            "A step says no with `guard condition else { throw reason }` or `try #when(condition)`, before its first change.",
            "throw CancellationError()"),
        ("private(set) var a = 0\n    @Action mutating func f() { a = true ? 1 : false }", "This does not type-check in the subset: the arms differ: int and bool.", "true ? 1 : false"),
        ("private(set) var a = 0\n    @Action func f() { }", "An action is a `mutating func` with a body.", "f"),
        ("private(set) var s: Set<Int> = Set(1...3)\n    var t: Set<Int> { s.unsupported() }", "`.unsupported(...)` on set(int) is not in the subset.",
            "unsupported"),
        ("private(set) var d: [Int: Int] = [:]\n    var n: Int { d.values.sorted().count }",
            "`.values` is asked which values it holds, or how many keys hold a passing one: `Set(d.values)`, `.contains(v)`, "
                + "`.allSatisfy { }`, `.contains { }`, `.count(where: { })`.", "sorted"),
        ("enum E { case a }\n    private(set) var e: E = .b", "`E` has no case `b`.", ".b"),
        ("enum E: String { case a }\n    private(set) var e = E.a\n    @Action mutating func f(x: E) { e = x }",
            "Say which values `x` can take with `@In(...)`.", "x: E"),
        ("private(set) var a = 0\n    var h: Int { [].count }", "An empty literal needs a place that says its type, such as a typed property.", "[]"),
        ("private(set) var a = 0\n    var twice: Int { if a > 0 { return 1 } }", "A helper's body is `let`, `if`, `guard`, `switch` and `return` in the subset, and every path ends in a value.",
            "var twice: Int { if a > 0 { return 1 } }"),
        ("private(set) var a = 0\n    var twice: Int { for _ in 0..<a { }; return 1 }", "A helper's body is `let`, `if`, `guard`, `switch` and `return` in the subset, and every path ends in a value.", "for _ in 0..<a { }"),
        ("private(set) var a = 0\n    func twice() -> Int { a * 2 }\n    var b: Int { twice(a) }", "`twice` is called as `twice()`.", "twice(a)"),
        ("private(set) var a = 0\n    private mutating func bump() -> Int { a += 1; return a }",
            "Write a mutating helper as a private method with no result or generic parameters.", "bump"),
        ("struct P: Hashable { var x: Int }\n    private(set) var p = P(0)", "Write `P(x:)`, every property in order.", "P(0)"),
        ("struct P: Hashable { var x = 0 }\n    private(set) var a = 0", "A struct of values holds only stored properties, written `var name: Type`.", "var x = 0"),
        ("private(set) var d: [Int: Int] = [1: 2, 1: 3]", "This key is in the literal twice; Swift stops the program there.", "1"),
        ("private(set) var d = [:]", "An empty literal needs a place that says its type, such as a typed property.", "[:]"),
        ("private(set) var d: [Int: Int] = Dictionary(uniqueKeysWithValues: [1, 2].map { k in (k, k) })",
            "Write `Dictionary(uniqueKeysWithValues: keys.map { key in (key, value) })`, with `keys` a set.", "[1, 2]"),
        ("private(set) var s: Set<Int> = []\n    var t: [Int] { s.map { $0 + 1 } }",
            "`.map` on a set gives an array in no fixed order; write `Set(values.map { ... })`.", "map"),
        ("private(set) var a: [Int] = []\n    var b: [Int] { a.reversed() }", "`.reversed(...)` on array(int) is not in the subset.", "reversed"),
        ("private(set) var s: Set<Bool> = []\n    var b: Bool { s.min()! }", "`.min()` is for a set or an array of `Int` in the subset.", "min"),
        ("private(set) var a = 0\n    var b: Int { min(a, 1, 2) }", "`min` takes two `Int`s in the subset.", "min(a, 1, 2)"),
        ("private(set) var s: Set<Int> = []\n    var b: [Int] { Array(s.prefix(1)) }", "`Array(....prefix(...))` takes an array in the subset.", "prefix"),
        ("private(set) var a = 0\n    @Assumption var still: Bool { a == 0 }",
            "An `@Assumption` reads constants and settings only; a claim about state is an `@Invariant`.", "a == 0"),
        ("private(set) var a = 0\n    @Temporal var t: TemporalProperty { .sometimes(a == 0) }",
            "Use a temporal operator such as `.eventually(p)`, `.eventuallyIfEver(p, q)` or `.all([first, second])`.",
            ".sometimes(a == 0)"),
        ("let n: Int\n    private(set) var a: Int\n    init(n: Int) { self.n = n + 1; a = 0 }", "`n` takes the parameter of the same name, unchanged.", "n + 1"),
        ("let n: Int\n    private(set) var a: Int\n    init(n: Int) { self.n = n }", "Give the property its starting value here or in `init`.", "private(set) var a: Int"),
        ("private(set) var a: Int\n    init(m: Int) { a = m }", "A parameter of `init` is a `let m` of the model, with the same name and type.", "m: Int"),
        ("private(set) var a = 0\n    @Step private func bump() -> Int { a }",
            "`bump` is marked @Step, but this model has no @Process to await it. Remove @Step, or add a @Process.", "@Step"),
        ("private(set) var window: ClosedRange<String> = \"a\"...\"z\"", "Use `Range<Int>` or `ClosedRange<Int>` for integer bounds.",
            "ClosedRange<String>"),
        (#"private(set) var name = "count: \(1)""#, "A string with interpolation is not in the subset.", #""count: \(1)""#),
        ("private(set) var a = 0\n    static func == (l: M, r: M) -> Bool { true }",
            "`M` has a hand-written `==`; remove it and let Swift synthesize it.", "=="),
        ("private(set) var a = 0\n    private func `assert`(_ c: Bool) -> Bool { true }\n    @Action mutating func f() { _ = assert(a == 0) }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "`assert`"),
        ("private(set) var a = 0\n    static func + (l: M, r: M) -> M { l }", "A hand-written operator `+` can replace the standard one the subset reads.", "+"),
        ("private(set) var count: Int = true", "`count` is int, not bool.", "true"),
        ("private(set) var value: TLAValue = 0", "The type `TLAValue` is not in the subset.", "TLAValue"),
        ("private(set) var items = []", "An empty literal needs a place that says its type, such as a typed property.", "[]"),
        ("struct Node: Hashable { var value: Int; var children: [Node] }\n    private(set) var root: Node = Node(value: 0, children: [])",
            "The type `Node` is not in the subset.", "Node"),
        ("struct Record: Hashable { let value = 1 }\n    private(set) var r: Record? = nil",
            "A struct of values holds only stored properties, written `var name: Type`.", "let value = 1"),
        ("struct Record: Hashable { var value: Int { 1 } }\n    private(set) var r: Record? = nil",
            "A struct of values holds only stored properties, written `var name: Type`.", "var value: Int { 1 }"),
        ("struct Record: Hashable { let value: Int; init(value: Int) { self.value = value + 1 } }\n    private(set) var r: Record? = nil",
            "A struct of values holds only stored properties, written `var name: Type`.", "init(value: Int) { self.value = value + 1 }"),
        ("struct Record: Hashable { @Doubled var value: Int }\n    private(set) var r: Record? = nil",
            "A struct of values holds only stored properties, written `var name: Type`.", "@Doubled var value: Int"),
        ("struct Record: Hashable { let missing: [Missing] }\n    private(set) var r: Record? = nil",
            "The type `Missing` is not in the subset.", "Missing"),
        ("struct Record: Hashable { let optional: Optional<String> }\n    private(set) var r: Record? = nil",
            "The type `Optional<String>` is not in the subset.", "Optional<String>"),
        ("struct Record<T>: Hashable { let value: T }\n    private(set) var r: Record<Int>? = nil", "A generic struct is not in the subset.", "Record"),
        ("struct Record { let callback: (Int) -> Int }\n    private(set) var r: Record? = nil",
            "`callback` stores a closure, and the checker cannot compare or copy what the closure captures. "
                + "Store a value instead, such as an enum case that names the behavior.", "(Int) -> Int"),
        ("@Doubled private(set) var value: Int = 1", "`@Doubled` is not in the subset on a state property.", "@Doubled"),
        ("@In(0...2) private(set) var extra = 0",
            "`@In` gives the values of a configuration `let` or a parameter. A state `var` starts at its value, or at each of "
                + "`#anyOf(values)`.", "@In(0...2)"),
        ("enum Phase: Int, CaseIterable { case waiting = true }\n    private(set) var count = 0",
            "An integer enum is `Int, CaseIterable` with decimal case values.", "Phase"),
        ("enum Phase: String, TLAValueType { case first }\n    private(set) var count = 0",
            "An enum is plain, `Int` or `String` here, and may be `CaseIterable`.", "TLAValueType"),
        ("enum Phase: String, CaseIterable { case first = \"same\", second = \"same\" }\n    private(set) var count = 0",
            "Two cases of `Phase` are written `same` outside Swift.", "second = \"same\""),
        ("enum Phase: String, CaseIterable { case first; case first }\n    private(set) var count = 0",
            "Two cases of `Phase` are written `first` outside Swift.", "first"),
    ] as [(String, String, String)])
    func whatIsOutsideTheSubsetIsRefusedWhereItIsWritten(member: String, message: String, place: String) throws {
        let source = "@TLAModel struct M {\n    \(member)\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == message)
        let bytes = Array(source.utf8)[diagnostic.span.utf8]
        #expect(String(decoding: bytes, as: UTF8.self) == place)
    }

    /// Swift the gate cannot translate still runs: that statement of an action, and the rest of the action after it,
    /// become untranslated Swift. The check runs it as compiled, and the export reads what it wrote from the check's
    /// results. The statements before it, here the `#when`, stay TLA+.
    @Test(arguments: [
        ("private(set) var a = 0", "while a < 3 { a += 1 }", ["a"]),
        ("private(set) var a = 0", "a = a ^ 1", ["a"]),
        ("private(set) var a = 0\n    private(set) var s: [Int] = [1]", "a = a ^ s.max()!", ["a", "s"]),  // a method on `s` may change it
        ("private(set) var a = 0", "a = (1 << 40) == 0 ? a : a ^ Int.max.bitWidth", ["a"]),
        ("private(set) var s: Set<Int> = []", "s.removeAll()", ["s"]),
        ("private(set) var a = 0\n    private(set) var b = 0", "var t = a\n        t += 1\n        b = t", ["b"]),
        ("private(set) var values: [Int: Int] = [:]", "values = Dictionary(uniqueKeysWithValues: (1...2).map { [n = 7] item in (item, n) })",
            ["values"]),
        ("private(set) var values = TotalMap(keys: [1], repeating: 0)", "values = values.mapValues { [n = 7] item in n + item }",
            ["values"]),
        ("private(set) var q = [1, 2]\n    private(set) var y = 0", "y = q.count + q.removeFirst()", ["q", "y"]),
    ] as [(String, String, [String])])
    func swiftTheGateCannotTranslateRunsUntranslated(fields: String, rest: String, written: [String]) throws {
        let source = "@TLAModel struct M {\n    \(fields)\n    @Action mutating func f() throws {\n        try #when(true)\n        \(rest)\n    }\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let body = try #require(model.actions.first?.body)
        guard body.count == 2, case .when = body[0], case .untranslated(let swift) = body[1] else {
            Issue.record("expected a #when then untranslated Swift: \(body)")
            return
        }
        #expect(swift.source == rest.replacingOccurrences(of: "\n        ", with: "\n"))
        #expect(Set(swift.writes.map { model.fields[$0].name.swift }) == Set(written))
        let exported = try model.exported()
        #expect(exported.untranslatedActions == ["f"])
        #expect(exported.tla.contains("SwiftResults"), "\(exported.tla)")
    }

    /// A model keeps the gate's refusal where untranslated Swift could not run faithfully: a model word the check must
    /// read, Swift the gate found wrong, or a model with services.
    @Test(arguments: [
        ("private(set) var a = 0", "a = a ^ 1\n        assert(a == 1)"),
        ("private(set) var a = 0", "while a < 3 { a += 1 }\n        try #when(a == 3)"),
        ("private(set) var a = 0", "a = b"),
        ("private(set) var a = 0", "#if DEBUG\n        a = a ^ 1\n        #else\n        a = a ^ 2\n        #endif"),
        ("private(set) var a = 0", "a = a ^ MemoryLayout<Int>.size"),
    ] as [(String, String)])
    func untranslatedSwiftKeepsTheGatesRefusal(fields: String, rest: String) {
        let source = "@TLAModel struct M {\n    \(fields)\n    @Action mutating func f() throws {\n        \(rest)\n    }\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    /// The same, for refusals with a rule of their own: the rule, and the place it points at.
    @Test(arguments: [
        ("private(set) var a = 0\n    var twice: Int { var b = a; return b * 2 }", GateRule.localShape, "var b = a"),
        ("struct P: Hashable { var x: Int }\n    private(set) var p = P(x: 0)\n    @Action mutating func f() { p.y = 1 }",
            GateRule.unknownMember, "y"),
        ("private(set) var count: Int = 0\n    static var initial: Self { .init(count: 1, count: 2) }",
            GateRule.preferredStartRepeatedField, "count: 2"),
    ] as [(String, GateRule, String)])
    func aRuledRefusalPointsWhereItIsWritten(member: String, rule: GateRule, place: String) throws {
        let source = "@TLAModel struct M {\n    \(member)\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.rule == rule)
        let bytes = Array(source.utf8)[diagnostic.span.utf8]
        #expect(String(decoding: bytes, as: UTF8.self) == place)
    }

    /// The reader knows which operation Swift runs only while the standard words keep their meaning.
    @Test(arguments: [
        ("typealias Int = Int8", "`typealias Int` changes what a standard name means for every model in the module: give the alias a name of its own.", "Int"),
        ("typealias IntegerLiteralType = Int16",
            "`typealias IntegerLiteralType` changes what a standard name means for every model in the module: give the alias a name of its own.", "IntegerLiteralType"),
        ("extension Set where Element == Int { func contains(_ x: Int) -> Bool { false } }",
            "An extension of `Set` can give a standard word another meaning for every model in the module.", "Set"),
        ("extension [Int] { var count: Int { 0 } }",
            "An extension of `[Int]`, which is `Array`, can give a standard word another meaning for every model in the module.", "[Int]"),
        ("extension Swift.Set where Element == Int { func contains(_ x: Int) -> Bool { false } }",
            "An extension of `Swift.Set`, which is `Set`, can give a standard word another meaning for every model in the module.",
            "Swift.Set"),
        ("typealias Bag = Set<Int>\nextension Bag { func contains(_ x: Int) -> Bool { false } }",
            "An extension of `Bag`, which is `Set`, can give a standard word another meaning for every model in the module.", "Bag"),
        ("typealias Bag<T: Hashable> = Swift.Set<T>\ntypealias Sack = Bag<Int>\nextension Sack { var isEmpty: Bool { true } }",
            "An extension of `Sack`, which is `Set`, can give a standard word another meaning for every model in the module.", "Sack"),
        ("enum Names { typealias Row = [Int] }\nextension Names.Row { var count: Int { 0 } }",
            "An extension of `Names.Row`, which is `Array`, can give a standard word another meaning for every model in the module.",
            "Names.Row"),
        ("extension Dictionary.Values where Value == Int { func contains(_ x: Int) -> Bool { false } }",
            "An extension of `Dictionary.Values`, which is `Dictionary`, can give a standard word another meaning for every model in the module.",
            "Dictionary.Values"),
        ("extension Set<Int> { func contains(_ x: Int) -> Bool { false } }",
            "An extension of `Set<Int>`, which is `Set`, can give a standard word another meaning for every model in the module.", "Set<Int>"),
        ("#if DEBUG\nextension Set where Element == Int { func contains(_ x: Int) -> Bool { false } }\n#endif",
            "An extension of `Set` can give a standard word another meaning for every model in the module.", "Set"),
        ("#if DEBUG\n#else\ntypealias Int = Int8\n#endif",
            "`typealias Int` changes what a standard name means for every model in the module: give the alias a name of its own.", "Int"),
        ("#if os(Linux)\nfunc max(_ a: Int, _ b: Int) -> Int { a }\n#endif",
            "A function named `max` hides the standard one the subset reads.", "max"),
        ("enum Light: CaseIterable { case red, green\n#if DEBUG\n    static var allCases: [Light] { [.red] }\n#endif\n}",
            "`Light` has a hand-written `allCases`; remove it and let Swift synthesize it.", "allCases"),
        ("infix operator <>", "A new operator is not in the subset.", "<>"),
        ("struct Z {}\nextension Z { func assert(_ condition: @autoclosure () -> Bool) {} }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("extension ModelDefinition {\n#if DEBUG\n    static func assert(_ condition: Bool) {}\n#endif\n}",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("struct Z {}\nextension Z { var assert: (Bool) -> Void { { _ in } } }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("struct Z {}\nextension Z { func `assert`(_ condition: Bool) {} }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "`assert`"),
        ("struct Z {}\nextension Z { struct assert { init(_ condition: Bool) {} } }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("struct Silent { init(_ condition: Bool) {} }\nextension M { typealias assert = Silent }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("struct assert { init(_ condition: Bool) {} }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("let assert: (Bool) -> Void = { _ in }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("protocol Quiet {}\nextension Quiet { func `assert`(_ condition: Bool) {} }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "`assert`"),
        ("extension M { private func `assert`(_ c: Bool) -> Bool { true } }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "`assert`"),
        ("func run(_ assert: (Bool) -> Void) { assert(true) }",
            "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it.", "assert"),
        ("func min(_ a: Int, _ b: Int) -> Int { b }", "A function named `min` hides the standard one the subset reads.", "min"),
        ("func + (l: Int, r: Int) -> Int { l }", "A hand-written operator `+` can replace the standard one the subset reads.", "+"),
        ("extension M { static func == (l: M, r: M) -> Bool { true } }",
            "`M` has a hand-written `==`; remove it and let Swift synthesize it.", "=="),
        ("enum Light: CaseIterable { case red, green\n    static var allCases: [Light] { [.red] } }",
            "`Light` has a hand-written `allCases`; remove it and let Swift synthesize it.", "allCases"),
        ("import Foundation", "A file with a model imports only SwiftTLA: `Foundation` can give standard words another meaning.", "Foundation"),
    ] as [(String, String, String)])
    func aFileThatRedefinesAStandardWordIsRefused(declaration: String, message: String, place: String) throws {
        let source = "\(declaration)\n@TLAModel struct M {\n    private(set) var a = 0\n    @Action mutating func f() { a = 100 + 100 }\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == message)
        let bytes = Array(source.utf8)[diagnostic.span.utf8]
        #expect(String(decoding: bytes, as: UTF8.self) == place)
    }

    /// A record the model holds. An extension that adds a conformance to it may add only one without an identity, and
    /// nothing stands in for its fields.
    static let holdsARecord = "@TLAModel struct M {\n    struct P: Hashable, Sendable { let x: Int }\n    private(set) var p = P(x: 0)\n"
        + "    @Action mutating func f() { p = P(x: 1) }\n}\n"

    @Test func theRecordModelIsAccepted() {
        #expect(Gate.check(source: Self.holdsARecord, file: "M.swift").diagnostics.isEmpty)
    }

    @Test(arguments: [
        ("extension M.P: Hashable {}",
            "An extension that gives `M.P` `Hashable` can compare its values by something other than their fields: declare the conformance on the type itself.", "Hashable"),
        ("extension M.P: `RawRepresentable` { init?(rawValue: Int) { nil } }",
            "An extension that gives `M.P` ``RawRepresentable`` can compare its values by something other than their fields: declare the conformance on the type itself.", "`RawRepresentable`"),
        ("extension M.P: Swift.Equatable {}",
            "An extension that gives `M.P` `Swift.Equatable`, which brings `Equatable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "Swift.Equatable"),
        ("extension M.P: Sendable & Hashable {}",
            "An extension that gives `M.P` `Sendable & Hashable`, which brings `Hashable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "Sendable & Hashable"),
        ("typealias Same = Sendable & Equatable\nextension M.P: Same {}",
            "An extension that gives `M.P` `Same`, which brings `Equatable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "Same"),
        ("protocol Keyed: RawRepresentable where RawValue == Int {}\nextension M.P: Keyed {}",
            "An extension that gives `M.P` `Keyed`, which brings `RawRepresentable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "Keyed"),
        ("extension M.P: OptionSet {}",
            "An extension that gives `M.P` `OptionSet` can compare its values by something other than their fields: declare the conformance on the type itself.", "OptionSet"),
        ("extension M.P: Strideable {}",
            "An extension that gives `M.P` `Strideable` can compare its values by something other than their fields: declare the conformance on the type itself.", "Strideable"),
        ("extension M.P: @retroactive Identifiable {}",
            "An extension that gives `M.P` `@retroactive Identifiable`, which brings `Identifiable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "@retroactive Identifiable"),
        ("protocol Codable: Hashable, Strideable {}\nextension M.P: Codable {}",
            "An extension that gives `M.P` `Codable`, which brings `Hashable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "Codable"),
        ("typealias CustomDebugStringConvertible = Hashable & Strideable\nextension M.P: CustomDebugStringConvertible {}",
            "An extension that gives `M.P` `CustomDebugStringConvertible`, which brings `Hashable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "CustomDebugStringConvertible"),
        ("enum N { protocol Sendable: Equatable {} }\nextension M.P: Sendable {}",
            "An extension that gives `M.P` `Sendable`, which brings `Equatable`, can compare its values by something other than their fields: declare the conformance on the type itself.", "Sendable"),
        ("typealias Q = M.P\nextension Q: Hashable {}",
            "An extension that gives `Q` `Hashable` can compare its values by something other than their fields: declare the conformance on the type itself.", "Hashable"),
        ("typealias Q = M.P\nextension Q { var rawValue: Int { 0 } }",
            "`Q` has a hand-written `rawValue`; remove it and let Swift synthesize it.", "rawValue"),
        ("extension M.P { var rawValue: Int { 0 } }",
            "`M.P` has a hand-written `rawValue`; remove it and let Swift synthesize it.", "rawValue"),
        ("extension M.P { var `rawValue`: Int { 0 } }",
            "`M.P` has a hand-written `rawValue`; remove it and let Swift synthesize it.", "`rawValue`"),
        ("protocol Keyed {}\nextension Keyed { var rawValue: Int { 0 } }\nextension M.P: Keyed {}",
            "`Keyed` has a hand-written `rawValue`; remove it and let Swift synthesize it.", "rawValue"),
    ] as [(String, String, String)])
    func anExtensionMayNotBringAnIdentity(declaration: String, message: String, place: String) throws {
        let source = Self.holdsARecord + declaration + "\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == message)
        #expect(String(decoding: Array(source.utf8)[diagnostic.span.utf8], as: UTF8.self) == place)
    }

    /// A type the check never compares may take any conformance: helpers, errors and classes beside a model.
    @Test func aTypeNoModelNamesTakesAnyConformance() {
        let source = Self.holdsARecord + "struct ViewState { let x: Int }\nextension ViewState: Equatable {}\n"
            + "struct LoadError {}\nextension LoadError: Error {}\nfinal class Store {}\nextension Store: Identifiable {}\n"
            + "struct Flags { var rawValue: Int }\n"
        #expect(Gate.check(source: source, file: "M.swift").diagnostics.isEmpty)
    }

    /// A file that imports a module the gate does not read can mean that module's protocol by an allowed name.
    @Test func anAllowedNameNeedsSwiftWhereAnotherModuleIsImported() {
        let source = "import Dependency\nextension M.P: Sendable {}\nextension M.P: Swift.CustomStringConvertible { var description: String { \"\" } }\n"
        let result = Gate.check(sources: [("M.swift", Self.holdsARecord), ("P.swift", source)])
        #expect(result.diagnostics.map(\.message) == [
            "An extension that gives `M.P` `Sendable` can compare its values by something other than their fields: declare the "
                + "conformance on the type itself."
        ])
    }

    /// `@_exported import` puts another module's names in every file of the module, so none of them can say `Sendable`
    /// bare and mean the standard one.
    @Test func anExportedImportReachesEveryFile() {
        let result = Gate.check(sources: [
            ("Exports.swift", "@_exported import Dependency\n"), ("M.swift", Self.holdsARecord + "extension M.P: Sendable {}\n")
        ])
        #expect(result.diagnostics.map(\.message) == [
            "An extension that gives `M.P` `Sendable` can compare its values by something other than their fields: declare the "
                + "conformance on the type itself."
        ])
    }

    /// An alias or a protocol in another file of the module can carry an identity into an extension.
    @Test func aConformanceFromAnotherFileIsRefused() throws {
        for names in ["typealias Same = Hashable", "protocol Same: Hashable {}"] {
            let result = Gate.check(sources: [("Names.swift", names), ("M.swift", Self.holdsARecord + "extension M.P: Same {}\n")])
            #expect(result.models.isEmpty)
            #expect(result.diagnostics.map(\.message) == [
                "An extension that gives `M.P` `Same`, which brings `Hashable`, can compare its values by something other than their "
                    + "fields: declare the conformance on the type itself."
            ])
        }
    }

    /// Conformances that bring no identity can still be added in an extension, directly or through the module's own names.
    @Test func aConformanceWithoutIdentityIsAccepted() {
        let source = "protocol Shown: CustomStringConvertible {}\ntypealias Safe = Sendable & Shown\n"
            + "@TLAModel struct M {\n    struct P: Hashable { let x: Int }\n    private(set) var a = 0\n    @Action mutating func f() { a = 1 }\n}\n"
            + "extension M.P: Safe, Swift.Sendable { var description: String { \"P\" } }\n"
        #expect(Gate.check(source: source, file: "M.swift").diagnostics.isEmpty)
    }

    /// Swift writes the raw value of an enum declared with a raw type, so nothing hand-written stands in for the cases.
    @Test func anEnumWithARawTypeIsAccepted() {
        let source = "@TLAModel struct M {\n    enum Light: Int, CaseIterable { case red, green }\n"
            + "    private(set) var a = Light.red\n    @Action mutating func f() { a = .green }\n}\n"
        #expect(Gate.check(source: source, file: "M.swift").diagnostics.isEmpty)
    }

    @Test func aReversedRangeIsACrashTheExportAsksAbout() throws {
        let source = """
            @TLAModel struct M {
                private(set) var low = 0
                private(set) var seen: Set<Int> = []
                @Action mutating func widen() { seen = Set(low...2); low += 1 }
                @Action mutating func fixed() { seen = Set(1...3) }
            }

            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let exported = try #require(result.models.first).exported()
        #expect(exported.tla.contains("widen_defined == low <= 2"), "\(exported.tla)")
        #expect(!exported.tla.contains("fixed_defined"))
    }

    @Test func enumsAndLiteralsBecomeTheCommittedModule() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Crossing.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Crossing.swift")
        #expect(result.diagnostics.isEmpty)
        let model = try #require(result.models.first)
        #expect(model.dump.contains("action change(to: enum(Light) in arrayElements(Light.allCases))"))
        #expect(model.dump.contains("constant stopped: set(enum(Light)) = set[Light.red]"))
        let exported = try model.exported()
        #expect(exported.tla == (try String(contentsOf: folder.appendingPathComponent("Exported/Crossing.tla"), encoding: .utf8)))
    }

    @Test func helpersBecomeDefinitionsAndFollowAnEarlierAssignment() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Thermostat.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Thermostat.swift")
        #expect(result.diagnostics.isEmpty)
        #expect(result.models.count == 2)
        for model in result.models {
            let committed = folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == (try String(contentsOf: committed, encoding: .utf8)))
        }
        let module = try #require(result.models.first).exported().tla
        // Before any assignment the helper is called by name.
        #expect(module.contains("/\\ within(after(by) - 20, 4)"))
        // After `room = after(by)`, `wanted` must read the new room, so its body is written in place.
        #expect(module.contains("mode' = (IF after(by) < low THEN heat"))
        // A parameter that shares a name with an action moves aside; the action keeps its name.
        #expect(module.contains("after(drift2) == room + drift2"))
    }

    @Test func structsOfValuesBecomeRecords() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Depot.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Depot.swift")
        #expect(result.diagnostics.isEmpty)
        let model = try #require(result.models.first)
        // An assignment to a part is the whole property with that part replaced.
        #expect(model.dump.contains("assign shelf = with(shelf, parcel: with(shelf.parcel, stamps: intAdd(shelf.parcel.stamps, 1)))"))
        let committed = try String(contentsOf: folder.appendingPathComponent("Exported/Depot.tla"), encoding: .utf8)
        #expect(try model.exported().tla == committed)
    }

    @Test func dictionariesBecomeFunctions() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Ballot.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Ballot.swift")
        #expect(result.diagnostics.isEmpty)
        #expect(result.models.count == 2)
        for model in result.models {
            let committed = folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == (try String(contentsOf: committed, encoding: .utf8)))
        }
        let module = try #require(result.models.first).exported().tla
        // `d[k]!` must find the key; a plain `d[k] = v` reads nothing and so asks for nothing.
        #expect(module.contains("ask_defined == \\A voter \\in {ann, bo, cy} : voter \\in DOMAIN asked"))
        #expect(module.contains("/\\ cast' = voter :> choice @@ cast"))
        // `d[k] == nil` is a test for the key.
        #expect(module.contains("voter \\notin DOMAIN cast"))
    }

    @Test func anAssumptionIsAskedOnceBeforeAnyState() throws {
        let source = """
            @TLAModel struct M {
                static let nodes: Set<Int> = Set(1...3)
                let other: Int
                private(set) var a = 0
                @Assumption var validOther: Bool { !Self.nodes.contains(other) && 6 / other > 0 }
                @Action mutating func f() throws { try #when(a < other); a += 1 }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty)
        let exported = try #require(result.models.first).exported()
        #expect(exported.tla.contains("validOther_defined == ~other \\in nodes => other /= 0\n\nASSUME validOther_defined\n"))
        #expect(exported.tla.contains("\n\nASSUME validOther\n"))
        #expect(!exported.configuration.contains("validOther"))
        // The model has a property `a`, so the prelude's own parameter moves aside.
        #expect(exported.tla.contains("SwiftDiv(a_, b) =="))
    }

    @Test func aTypeAliasIsAnotherNameForItsType() throws {
        let source = "@TLAModel struct M {\n    typealias Seat = Int\n    typealias Row = [Seat]\n    private(set) var row: Row = [1]\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty)
        #expect(try #require(result.models.first).fields.first?.type == .array(.int))
    }

    @Test func aNumberTLCCannotHoldUsesExactWordsInThePredicate() throws {
        let source = "@TLAModel struct M {\n    private(set) var a = 0\n    @Invariant var small: Bool { a < 3_000_000_000 }\n}\n"
        let model = try #require(Gate.check(source: source, file: "M.swift").models.first)
        let module = try model.exported()
        #expect(!module.tla.contains("3000000000"))
        #expect(module.tla.contains(#"small == __SwiftIntLess(a, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 45776, 24064>>)"#))
    }

    @Test func positionsEndsAndExtremesBecomeTheCommittedModule() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Shelf.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Shelf.swift")
        #expect(result.diagnostics.isEmpty)
        #expect(result.models.count == 2)
        for model in result.models {
            let committed = folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == (try String(contentsOf: committed, encoding: .utf8)))
        }
        let module = try #require(result.models.first).exported().tla
        // The least member is chosen by its order, not by how a set happens to be stored.
        #expect(module.contains("SwiftMin(s) == CHOOSE x \\in s : \\A y \\in s : x <= y"))
        // A module carries only the definitions it uses.
        #expect(!module.contains("SwiftDiv"))
        // `insert(_:at:)` stops the program unless the position is an index or the length.
        #expect(module.contains("=> position \\in 0..Len(row)\n"))
    }

    @Test func collectionOperationsBecomeTheCommittedModule() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Printer.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Printer.swift")
        #expect(result.diagnostics.isEmpty)
        #expect(result.models.count == 2)
        for model in result.models {
            let committed = folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == (try String(contentsOf: committed, encoding: .utf8)))
        }
        let module = try #require(result.models.first).exported().tla
        // TLC evaluates both sides of `\/` in a guard, so a right side that can trap goes under IF.
        #expect(module.contains("/\\ IF Len(queue) = 0 THEN TRUE ELSE queue[Len(queue) - 1 + 1] < job"))
        #expect(module.contains("tray = <<plain, Glossy>>"))
    }

    @Test func temporalClaimsAndConstraintsReachTheConfiguration() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Lift.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Lift.swift")
        #expect(result.diagnostics.isEmpty)
        #expect(result.models.count == 2)
        for model in result.models {
            let committed = folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == (try String(contentsOf: committed, encoding: .utf8)))
        }
        let exported = try #require(result.models.first).exported()
        #expect(exported.configuration.contains("PROPERTY theLowestCallIsServed\nCONSTRAINT fewServed\n"))
        #expect(exported.tla.contains("theLowestCallIsServed == \\A at \\in floors : "))
        #expect(try result.models[1].exported().tla.contains("theCallIsServed == called ~> floor = 1"))
    }

    @Test func settingsBecomeConstantsWithTheGivenValues() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let source = try String(contentsOf: folder.appendingPathComponent("Models/Tank.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Tank.swift", values: ["capacity": "3", "open": "[.inlet, .outlet]"])
        #expect(result.diagnostics.isEmpty)
        let exported = try #require(result.models.first).exported()
        #expect(exported.tla == (try String(contentsOf: folder.appendingPathComponent("Exported/Tank.tla"), encoding: .utf8)))
        #expect(exported.configuration.contains("CONSTANT capacity = 3\nCONSTANT open = {inlet, outlet}\n"))
        // Without a value the module is the same and the configuration says what is missing.
        let bare = try #require(Gate.check(source: source, file: "Tank.swift").models.first).exported()
        #expect(bare.tla == exported.tla)
        #expect(bare.configuration.contains("\\* CONSTANT capacity = (give a value)"))
        let wrong = Gate.check(source: source, file: "Tank.swift", values: ["capacity": "true"])
        #expect(wrong.diagnostics.map(\.message) == ["The value given for `capacity` (true) is not int."])
    }

    @Test func aHelperThatCallsItselfIsRefused() {
        let source = "@TLAModel struct M {\n    private(set) var a = 0\n    func f(_ n: Int) -> Int { n == 0 ? 0 : g(n - 1) }\n"
            + "    func g(_ n: Int) -> Int { f(n) }\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        // Each helper on the cycle is refused at its own name.
        #expect(result.diagnostics.map(\.message) == ["f", "g"].map {
            "`\($0)` calls itself, directly or through another helper; that is not in the subset yet."
        })
        #expect(result.diagnostics.map(\.line) == [3, 4])
    }

    @Test func aFileEnumTheModelCannotUseIsRefusedOnlyWhenNamed() {
        let unused = Gate.check(source: "enum Odd { case a(Double) }\n@TLAModel struct M {\n    private(set) var a = 0\n}\n", file: "M.swift")
        #expect(unused.diagnostics.isEmpty)
        let used = Gate.check(source: "enum Odd { case a(Double) }\n@TLAModel struct M {\n    private(set) var a: Odd = .a\n}\n", file: "M.swift")
        #expect(used.diagnostics.map(\.message) == ["The type `Odd` is not in the subset."])
    }

    @Test func aDiagnosticCarriesItsLineAndColumn() {
        let result = Gate.check(source: "@TLAModel struct M {\n    private(set) var a = 0\n    @Action mutating func f() { a = b }\n}\n", file: "M.swift")
        #expect(result.diagnostics.map(\.description) == ["M.swift:3:37: error: `b` is not a property, parameter or `let` of this model."])
    }

    @Test func aStructWithoutTheMarkIsNotAModel() {
        let result = Gate.check(source: "struct Plain { var a = 0.5 }", file: "P.swift")
        #expect(result.models.isEmpty && result.diagnostics.isEmpty)
    }
}
