import SwiftTLAGateCore
import Testing

/// A member Swift picks over the standard one changes what the author's compiled code does, while the gate still reads
/// the standard meaning: `#check` says held and TLC on the export says violated. The gate cannot see whether a type from
/// another module is a protocol that `Array`, `Set`, `Dictionary`, `Bool` or `Int` adopt, so an extension of such a type
/// may not declare a member named like a word, and may not pick out adopters with `where`.
struct ShadowingExtensionGateTests {
    /// Review 639's VShadow model: in TLC each claim is violated after one step; with the extension below, `#check` said held.
    private static let model = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel public struct VShadow {
            public private(set) var d: [Int: Bool] = [1: false, 2: false]
            public private(set) var s: Set<Int> = []
            @Action public mutating func set(@In(1...2) _ k: Int) throws {
                try #when(d[k] == false)
                d[k] = true
                s.insert(k)
            }
            @Invariant var newForm: Bool { d.values.filter { $0 }.count == 0 }
            @Invariant var newForm2: Bool { d.values.count(where: { $0 }) == 0 }
            @Invariant var oldForm: Bool { s.allSatisfy { $0 > 5 } }
        }
        """

    private static let elsewhere = "is not declared in this module, so the gate cannot tell whether `Array`, `Set`, `Dictionary`, "
        + "`Bool` or `Int` adopt it, as they adopt `CustomDebugStringConvertible`"
    private static let instead = "Write a function of your own with a name the subset does not use, or move the extension to a "
        + "target that the SwiftTLAGate plugin does not check."

    private static func refusals(_ files: [(file: String, source: String)]) -> [(message: String, place: String)] {
        let result = Gate.check(sources: files)
        if !result.diagnostics.isEmpty { #expect(result.models.isEmpty) }
        return result.diagnostics.map { diagnostic in
            let source = files.first { $0.file == diagnostic.span.file }?.source ?? ""
            return (diagnostic.message, String(decoding: Array(source.utf8)[diagnostic.span.utf8], as: UTF8.self))
        }
    }

    @Test func theModelAloneIsAccepted() {
        let result = Gate.check(source: Self.model, file: "VShadow.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.count == 1)
    }

    /// The extension of review 639, in the model's own file and in a file without a model.
    @Test(arguments: [true, false])
    func aProtocolExtensionThatPicksOutStandardCollectionsIsRefused(sameFile: Bool) throws {
        let shadow = """
            extension CustomDebugStringConvertible where Self: Sequence {
                public func filter(_ p: (Element) throws -> Bool) rethrows -> [Element] { [] }
                public func count(where p: (Element) throws -> Bool) rethrows -> Int { 0 }
                public func allSatisfy(_ p: (Element) throws -> Bool) rethrows -> Bool { true }
            }
            """
        let files: [(file: String, source: String)] =
            sameFile ? [("VShadow.swift", Self.model + "\n" + shadow)] : [("Shadow.swift", shadow), ("VShadow.swift", Self.model)]
        let found = Self.refusals(files)
        let refusal = try #require(found.first, "nothing was refused")
        #expect(found.count == 1)
        #expect(refusal.place == "where Self: Sequence")
        #expect(refusal.message == "`CustomDebugStringConvertible` \(Self.elsewhere); this `where` clause picks out the types that "
            + "get the extension's members, and the gate would still read their standard words with the standard meaning. "
            + Self.instead)
    }

    /// Without `where`, each member named like a word is refused where it is declared.
    @Test func anUnconstrainedForeignExtensionMayNotDeclareAWord() {
        let shadow = """
            extension Encodable {
                func allSatisfy(_ predicate: (Int) -> Bool) -> Bool { true }
                var isEmpty: Bool { true }
                init(seats: Int) { fatalError() }
                subscript(seat: Int) -> Int { 0 }
                func describeSeat() -> Int { 0 }
            }
            extension CBool { mutating func toggle() {} }
            """
        let found = Self.refusals([("Shadow.swift", shadow), ("VShadow.swift", Self.model)])
        #expect(found.map(\.place) == ["allSatisfy", "isEmpty", "init", "subscript", "toggle"])
        let isEmpty = "`Encodable` \(Self.elsewhere); if it does, Swift can call this extension's `isEmpty` where a model writes "
            + "that standard word, while the gate reads the standard meaning. \(Self.instead)"
        #expect(found.map(\.message).contains(isEmpty))
        #expect(found.last?.message.hasPrefix("`CBool` ") == true)
    }

    /// A word that only this module's sources write counts too.
    @Test func aMemberNamedLikeAWordAModelWritesIsRefused() {
        let shadow = "extension CustomDebugStringConvertible { func seatsLeft() -> Int { 0 } }"
        let model = """
            @TLAModel struct Hall {
                private(set) var n = 0
                @Action mutating func f() { n = 1 }
            }
            func helper(_ x: [Int]) -> Int { x.seatsLeft() }
            """
        let found = Self.refusals([("Shadow.swift", shadow), ("Hall.swift", model)])
        #expect(found.map(\.place) == ["seatsLeft"])
    }

    /// Swift's own aliases of standard types are standard types.
    @Test func anExtensionOfALiteralTypeAliasIsRefused() {
        let found = Self.refusals([("Shadow.swift", "extension IntegerLiteralType { var isEmpty: Bool { true } }"),
            ("VShadow.swift", Self.model)])
        #expect(found.map(\.message) == [
            "An extension of `IntegerLiteralType`, which is `Int`, can give a standard word another meaning for every model in the module."
        ])
    }

    /// An alias in another file reaches its standard type as one in the same file does.
    @Test func anAliasFromAnotherFileIsFollowed() {
        let found = Self.refusals([("Alias.swift", "typealias Row = [Int]"), ("Shadow.swift", "extension Row { var label: Int { 0 } }"),
            ("VShadow.swift", Self.model)])
        #expect(found.map(\.message) == [
            "An extension of `Row`, which is `Array`, can give a standard word another meaning for every model in the module."
        ])
    }

    /// Ordinary extensions stay accepted: of the module's own types, with any names, and of another module's type with
    /// names the subset does not use.
    @Test func ordinaryExtensionsAreAccepted() {
        let ordinary = """
            struct Ticket: Hashable { var seat: Int }
            protocol Priced { var price: Int { get } }
            extension Ticket: Priced {
                var price: Int { seat * 2 }
                var isEmpty: Bool { seat == 0 }
                func filter(_ keep: (Int) -> Bool) -> Bool { keep(seat) }
            }
            extension Priced where Self: Hashable { var doubled: Int { price * 2 } }
            enum Venue { struct Row { var n: Int } }
            extension Venue.Row { var count: Int { n } }
            extension CustomDebugStringConvertible { var shortDescription: String { "" } }
            """
        let result = Gate.check(sources: [("Ticket.swift", ordinary), ("VShadow.swift", Self.model)])
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
        #expect(result.models.count == 1)
    }

    /// The other half: a module the gate never reads, imported by a file without a model, can still add
    /// `extension Array { var isEmpty }`. Swift's MemberImportVisibility keeps it out of every file that does not import
    /// that module, and the record the build plugin compiles into the target refuses to compile without it.
    @Test func theRecordRequiresMemberImportVisibility() {
        let guardText = Gate.recordGuard(module: "MyModels")
        #expect(guardText.hasPrefix("#if !hasFeature(MemberImportVisibility)\n#error(\"SwiftTLAGate: add "
            + ".enableUpcomingFeature(\\\"MemberImportVisibility\\\") to the swiftSettings of the target of module MyModels"))
        #expect(guardText.hasSuffix("\")\n#endif"))
        #expect(guardText.contains("extension Array { var isEmpty }"))
    }
}
