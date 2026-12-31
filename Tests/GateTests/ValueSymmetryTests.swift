import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

/// Which enums a model treats alike, read from its code: the condition for checking one state of each family of states
/// that differ only by swapping cases.
struct ValueSymmetryTests {
    private func models(_ source: String) throws -> [String: Model] {
        let result = Gate.check(source: Self.menu + source, file: "Deli.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return Dictionary(uniqueKeysWithValues: result.models.map { ($0.name.swift, $0) })
    }

    private func symmetry(_ model: Model?) -> Model.ValueSymmetry? {
        model?.valueSymmetries.first { $0.type.name == "MenuItem" && $0.isSymmetric }
    }

    private func claim(_ name: String, in model: Model) -> Model.ClaimKey? {
        if let index = model.claims.firstIndex(where: { $0.name.swift == name }) { return .claim(index) }
        return model.temporals.firstIndex { $0.name.swift == name }.map { .temporal($0) }
    }

    private func names(_ cases: Set<Int>?, _ symmetry: Model.ValueSymmetry) -> Set<String>? {
        cases.map { Set($0.map { symmetry.type.cases[$0].name }) }
    }

    static let menu = """
        enum MenuItem: String, CaseIterable, Hashable, Sendable {
            case blt, grilledCheese, reuben, hotDog
        }

        enum Buzzer: Int, CaseIterable, Hashable, Sendable {
            case one = 1, two, three, four, five
        }

        """

    static let kitchen = """
        @TLAModel
        struct Kitchen {
            @Outputs
            enum Call: Hashable, Sendable {
                case ready(number: Buzzer, item: MenuItem)
            }

            struct Ticket: Hashable, Sendable {
                let number: Buzzer
                let item: MenuItem
            }

            enum Grill: Hashable, Sendable {
                case empty
                case cooking(ticket: Ticket)
            }

            private(set) var tickets: [Ticket] = []
            private(set) var grill: Grill = .empty

            @Action mutating func accept(number: Buzzer, item: MenuItem) throws {
                try #when(!tickets.contains { ticket in ticket.number == number })
                tickets.append(Ticket(number: number, item: item))
            }

            @Action mutating func prepare() throws {
                try #when(!tickets.isEmpty && grill == .empty)
                grill = .cooking(ticket: tickets[0])
            }

            @Invariant var firstInFirstOut: Bool {
                grill == .empty || grill == .cooking(ticket: tickets[0])
            }
        }

        """

    @Test func aKitchenThatOnlyStoresFillingsTreatsThemAlike() throws {
        let kitchen = try #require(try models(Self.kitchen)["Kitchen"])
        let symmetry = try #require(symmetry(kitchen))
        #expect(symmetry.fixed.isEmpty)
        #expect(!symmetry.choosesAmong)
        #expect(names(symmetry.claims[try #require(claim("firstInFirstOut", in: kitchen))], symmetry) == [])
        // Buzzer is written as numbers, so its values are not plain text the check can swap.
        #expect(kitchen.valueSymmetries.count == 1)
    }

    @Test func aClaimKeepsTheFillingsItNames() throws {
        let till = try #require(try models(Self.kitchen + Self.till)["Till"])
        let symmetry = try #require(symmetry(till))
        #expect(symmetry.fixed.isEmpty)
        // `pickup` chooses among sandwiches; the check confirms there is never more than one to pick from.
        #expect(symmetry.choosesAmong)
        for name in ["rightSandwich", "allBusy", "everyBuzzerComesBack"] {
            #expect(names(symmetry.claims[try #require(claim(name, in: till))], symmetry) == [], "\(name)")
        }
        #expect(names(symmetry.claims[try #require(claim("bothReady", in: till))], symmetry) == ["blt", "grilledCheese"])
    }

    @Test(arguments: [false, true])
    func claimsInspectSharedHelpersIndependently(orderDependent: Bool) throws {
        let selection = orderDependent ? "#choose(from: items) { _ in true }" : "MenuItem.blt"
        let shelf = try #require(try models("""
            @TLAModel
            struct Shelf {
                private(set) var items: Set<MenuItem> = []
                @Action mutating func add(_ item: MenuItem) { items.insert(item) }
                private var selected: MenuItem { \(selection) }
                @Invariant var noReuben: Bool { items.isEmpty || selected != .reuben }
                @Invariant var noHotDog: Bool { items.isEmpty || selected != .hotDog }
            }
            """)["Shelf"])
        let symmetry = try #require(symmetry(shelf))
        #expect(symmetry.fixed.isEmpty)
        #expect(!symmetry.choosesAmong)
        for (name, filling) in [("noReuben", "reuben"), ("noHotDog", "hotDog")] {
            let key = try #require(claim(name, in: shelf))
            if orderDependent {
                #expect(symmetry.claims[key] == nil, "\(name)")
            } else {
                #expect(names(symmetry.claims[key], symmetry) == ["blt", filling], "\(name)")
            }
        }
    }

    @Test("Only an attempted choice can supply uniqueness evidence", arguments: [false, true])
    func choiceInAnActionOrGetter(getter: Bool) throws {
        let selection = "#choose(from: items) { _ in true }"
        let shelf = try #require(try models("""
            @TLAModel
            struct Shelf {
                private(set) var items: Set<MenuItem> = []
                private var selected: MenuItem { \(selection) }
                @Action mutating func add(_ item: MenuItem) { items.insert(item) }
                @Action mutating func remove() throws {
                    try #when(!items.isEmpty)
                    let item = \(getter ? "selected" : selection)
                    items.remove(item)
                }
            }
            """)["Shelf"])
        let facts = try #require(shelf.valueSymmetries.first { $0.type.name == "MenuItem" })
        #expect(facts.isSymmetric == !getter)
        #expect(facts.choosesAmong == !getter)
    }

    @Test func codeThatNamesAFillingKeepsItInPlace() throws {
        let source = Self.kitchen.replacingOccurrences(of: "tickets.append(Ticket(number: number, item: item))",
            with: "tickets.append(Ticket(number: number, item: item == .reuben ? .blt : item))")
        let symmetry = try #require(symmetry(try models(source)["Kitchen"]))
        #expect(names(symmetry.fixed, symmetry) == ["reuben", "blt"])
    }

    @Test func anOrderOfTheCasesTellsThemApart() throws {
        for (old, new) in [
            ("tickets.append(Ticket(number: number, item: item))",
             "tickets.append(Ticket(number: number, item: MenuItem.allCases[0]))"),
            ("private(set) var grill: Grill = .empty",
             "private(set) var grill: Grill = .empty\n    private(set) var note = \"blt\"")
        ] {
            let source = Self.kitchen.replacingOccurrences(of: old, with: new)
            #expect(symmetry(try models(source)["Kitchen"]) == nil, "\(new)")
        }
    }

    static let till = """
        @TLAModel
        struct Till {
            @Outputs
            enum Counter: Hashable, Sendable {
                case buzzer(number: Buzzer)
                case ready(number: Buzzer)
                case sandwich(item: MenuItem)
            }

            @Linked(capacity: 5) var kitchen = Kitchen()

            let menu: Set<MenuItem>

            enum BuzzerState: Hashable, Sendable {
                case onRack
                case out(ordered: MenuItem)
            }

            struct Sandwich: Hashable, Sendable {
                let number: Buzzer
                let item: MenuItem
            }

            private(set) var rack: [Buzzer] = [.one, .two, .three, .four, .five]
            private(set) var buzzers: TotalMap<Buzzer, BuzzerState> = TotalMap(repeating: .onRack)
            private(set) var toGoWindow: Set<Sandwich> = []

            init(menu: Set<MenuItem>) {
                self.menu = menu
            }

            @Action mutating func order(@In(\\Self.menu) _ item: MenuItem) throws {
                try #when(!rack.isEmpty)
                let number = rack[0]
                rack.remove(at: 0)
                buzzers[number] = .out(ordered: item)
                try $kitchen.send(.accept(number: number, item: item))
                outputs.buzzer(number: number)
            }

            @Outputs(of: \\Self.$kitchen)
            private mutating func receive(_ call: Kitchen.Call) {
                switch call {
                case .ready(let number, let item):
                    toGoWindow.insert(Sandwich(number: number, item: item))
                    outputs.ready(number: number)
                }
            }

            @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
                try #when(toGoWindow.contains { sandwich in sandwich.number == number })
                let sandwich = #choose(from: toGoWindow) { sandwich in sandwich.number == number }
                toGoWindow.remove(sandwich)
                buzzers[number] = .onRack
                rack = [number] + rack
                outputs.sandwich(item: sandwich.item)
            }

            @Invariant var rightSandwich: Bool {
                toGoWindow.allSatisfy { sandwich in buzzers[sandwich.number] == .out(ordered: sandwich.item) }
            }

            @Reachable var allBusy: Bool { rack.isEmpty }

            @Reachable var bothReady: Bool {
                toGoWindow.contains(Sandwich(number: .one, item: .blt))
                    && toGoWindow.contains(Sandwich(number: .two, item: .grilledCheese))
            }

            @AlwaysEventually var everyBuzzerComesBack: Bool {
                Buzzer.allCases.allSatisfy { number in buzzers[number] == .onRack }
            }
        }

        """

    @Test func theOneModelDeliTreatsFillingsAlike() throws {
        let source = """
            @TLAModel
            struct SwapTill {
                enum BuzzerState: Hashable, Sendable {
                    case onRack
                    case out(ordered: MenuItem)
                }

                struct Sandwich: Hashable, Sendable {
                    let number: Buzzer
                    let item: MenuItem
                }

                let menu: Set<MenuItem>

                private(set) var rack: [Buzzer] = [.one, .two, .three]
                private(set) var buzzers: TotalMap<Buzzer, BuzzerState> = TotalMap(repeating: .onRack)
                private(set) var tickets: [Sandwich] = []
                private(set) var window: Set<Sandwich> = []

                init(menu: Set<MenuItem>) {
                    self.menu = menu
                }

                @Action mutating func order(@In(\\Self.menu) _ item: MenuItem) throws {
                    try #when(!rack.isEmpty)
                    let number = rack[0]
                    rack.remove(at: 0)
                    buzzers[number] = .out(ordered: item)
                    tickets.append(Sandwich(number: number, item: item))
                }

                @Action mutating func cook() throws {
                    try #when(!tickets.isEmpty)
                    window.insert(tickets[0])
                    tickets.remove(at: 0)
                }

                @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
                    try #when(window.contains { sandwich in sandwich.number == number })
                    let sandwich = #choose(from: window) { sandwich in sandwich.number == number }
                    window.remove(sandwich)
                    buzzers[number] = .onRack
                    rack = [number] + rack
                }

                @Invariant var rightSandwich: Bool {
                    window.allSatisfy { sandwich in buzzers[sandwich.number] == .out(ordered: sandwich.item) }
                }
            }
            """
        let till = try #require(try models(source)["SwapTill"])
        let symmetry = try #require(symmetry(till), "\(till.valueSymmetries)")
        #expect(symmetry.choosesAmong)
        #expect(till.valueTexts != nil)
    }
}
