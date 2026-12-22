import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import TLAPlusParser
import Testing

/// `#choose`, `filter` and one-level optionals.
@Suite struct ChoiceAndOptionalExportTests {
    static let at = SourceSpan(file: "Seats.swift", utf8: 0..<0)

    /// `var free: Set<Int> = Set(1...3)`, `var holder: Int? = nil`, and
    ///
    ///     @Action mutating func take() throws {
    ///         try #when(holder == nil)
    ///         try #when(!free.isEmpty)
    ///         let pick = #choose(from: free) { seat in free.allSatisfy { other in seat <= other } }
    ///         holder = pick
    ///         free = free.subtracting(free.filter { seat in seat == pick })
    ///     }
    ///     @Action mutating func give() throws {
    ///         try #when(holder != nil)
    ///         free = free.union((1...3).filter { seat in seat == holder! })
    ///         holder = nil
    ///     }
    ///     @Invariant var heldSeatIsNotFree: Bool { holder == nil || !free.contains(holder!) }
    ///
    /// With `unique` false the choice is `{ seat in seat >= 1 }`, which several seats match.
    static func seats(unique: Bool) throws -> Model {
        let at = Self.at
        func apply(_ op: Op, _ operands: Expr...) throws -> Expr { try .apply(op, operands, at: at) }
        let seats = Expr.field(FieldID(0), .set(.int), at: at)
        let holder = Expr.field(FieldID(1), .optional(.int), at: at)
        let seat = Expr.local(LocalID(0), .int, at: at), other = Expr.local(LocalID(1), .int, at: at)
        let pick = Expr.local(LocalID(2), .int, at: at)
        let all = try apply(.rangeMembers, apply(.closedRange, .int(1, at: at), .int(3, at: at)))
        let lowest = try Expr.quantified(.allSatisfy, LocalID(1), over: seats, body: apply(.intLessOrEqual, seat, other), at: at)
        let wanted = unique ? lowest : try apply(.intGreaterOrEqual, seat, .int(1, at: at))
        let take: [Stmt] = [
            .when(try apply(.optionalIsNil, holder), at),
            .when(try apply(.not, apply(.setIsEmpty, seats)), at),
            .local(LocalID(2), try .quantified(.choose, LocalID(0), over: seats, body: wanted, at: at), at),
            .assign(FieldID(1), try apply(.optionalSome, pick), at),
            .assign(
                FieldID(0),
                try apply(.setSubtracting, seats, .quantified(.filter, LocalID(0), over: seats, body: apply(.equal, seat, pick), at: at)), at),
        ]
        let held = try apply(.optionalUnwrap, holder)
        let give: [Stmt] = [
            .when(try apply(.not, apply(.optionalIsNil, holder)), at),
            .assign(FieldID(0), try apply(.setUnion, seats, .quantified(.filter, LocalID(0), over: all, body: apply(.equal, seat, held), at: at)), at),
            .assign(FieldID(1), try .none(.int, at: at), at),
        ]
        return try Model(
            name: Name("Seats"), span: at, constants: [],
            fields: [
                .init(name: Name("free"), type: .set(.int), start: .value(all), span: at),
                .init(name: Name("holder"), type: .optional(.int), start: .value(try .none(.int, at: at)), span: at),
            ],
            locals: [
                .init(name: Name("seat"), type: .int, span: at), .init(name: Name("other"), type: .int, span: at),
                .init(name: Name("pick"), type: .int, span: at),
            ],
            actions: [
                .init(name: Name("take"), parameters: [], fairness: .none, body: take, span: at),
                .init(name: Name("give"), parameters: [], fairness: .none, body: give, span: at),
            ],
            claims: [
                .init(
                    name: Name("heldSeatIsNotFree"), role: .invariant,
                    condition: try apply(.or, apply(.optionalIsNil, holder), apply(.not, apply(.setContains, seats, held))), span: at)
            ])
    }

    @Test func nilIsOneModelValue() throws {
        let exported = try Self.seats(unique: true).exported()
        #expect(exported.tla.contains("CONSTANT None\n"), "\(exported.tla)")
        #expect(exported.tla.contains("/\\ holder = None\n"))
        #expect(exported.tla.contains("/\\ holder \\in Int \\union {None}"))
        #expect(exported.configuration.contains("CONSTANT None = None\n"))
    }

    @Test func chooseNeedsAtLeastOneMatchAndTakesTheMinimum() throws {
        let exported = try Self.seats(unique: true).exported()
        #expect(exported.tla.contains("LET pick == SwiftMin({seat \\in free : \\A other \\in free : seat <= other}) IN "), "\(exported.tla)")
        #expect(exported.tla.contains("{seat \\in free : \\A other \\in free : seat <= other} /= {}"))
        #expect(exported.configuration.contains("INVARIANT take_defined\n"))
        let several = try Self.seats(unique: false).exported()
        #expect(several.tla.contains("SwiftMin({seat \\in free : seat >= 1})"))
        #expect(!several.tla.contains("Cardinality("))
    }

    @Test func unwrappingIsCheckedOnlyWhereSwiftReachesIt() throws {
        let exported = try Self.seats(unique: true).exported()
        // `give` unwraps after its guard; the claim unwraps on the right of `||`.
        #expect(exported.tla.contains("give_defined == ~holder = None => (\\A seat \\in 1..3 : holder /= None)"), "\(exported.tla)")
        #expect(exported.tla.contains("heldSeatIsNotFree_defined == holder = None \\/ holder /= None"))
    }

    @Test func anOptionalOfAnOptionalCannotBeBuilt() throws {
        #expect(throws: Expr.Malformed.self) { try Expr.none(.optional(.int), at: Self.at) }
        let value = try Expr.apply(.optionalSome, [.int(1, at: Self.at)], at: Self.at)
        #expect(throws: Expr.Malformed.self) { try Expr.apply(.optionalSome, [value], at: Self.at) }
    }

    @Test(arguments: [false, true]) func theModuleParsesAndMatchesItsGoldenFile(unique: Bool) throws {
        let exported = try Self.seats(unique: unique).exported()
        let tree = Parser.parse(source: exported.tla)
        #expect(!tree.hasError, "\(exported.tla)")
        #expect(tree.description == exported.tla)
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Goldens").appendingPathComponent(unique ? "Seats" : "SeatsAmbiguous")
        let module = folder.appendingPathComponent("Seats.tla"), configuration = folder.appendingPathComponent("Seats.cfg")
        if ProcessInfo.processInfo.environment["SWIFTTLA_RECORD_GOLDENS"] == "1" {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try exported.tla.write(to: module, atomically: true, encoding: .utf8)
            try exported.configuration.write(to: configuration, atomically: true, encoding: .utf8)
        }
        #expect(try String(contentsOf: module, encoding: .utf8) == exported.tla)
        #expect(try String(contentsOf: configuration, encoding: .utf8) == exported.configuration)
    }
}
