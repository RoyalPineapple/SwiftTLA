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

    private static let body639 = """
            public func filter(_ p: (Element) throws -> Bool) rethrows -> [Element] { [] }
            public func count(where p: (Element) throws -> Bool) rethrows -> Int { 0 }
            public func allSatisfy(_ p: (Element) throws -> Bool) rethrows -> Bool { true }
        """

    private static func word(_ type: String, _ word: String) -> String {
        "`\(type)` \(elsewhere); if it does, Swift can call this extension's `\(word)` where a model writes that standard word, "
            + "while the gate reads the standard meaning. \(instead)"
    }

    /// The extension of review 639, in the model's own file and in a file without a model. Each member is refused by its
    /// name; the `where` clause only narrows which types get the members.
    @Test(arguments: [true, false])
    func aProtocolExtensionThatPicksOutStandardCollectionsIsRefused(sameFile: Bool) {
        let shadow = "extension CustomDebugStringConvertible where Self: Sequence {\n\(Self.body639)\n}"
        let files: [(file: String, source: String)] =
            sameFile ? [("VShadow.swift", Self.model + "\n" + shadow)] : [("Shadow.swift", shadow), ("VShadow.swift", Self.model)]
        let found = Self.refusals(files)
        #expect(found.map(\.place) == ["filter", "count", "allSatisfy"])
        #expect(found.first?.message == Self.word("CustomDebugStringConvertible", "filter"))
    }

    /// Review 679, finding 1: a nested alias of another module's protocol is not a type this module declares, wherever the
    /// alias is written: in a namespace, in an extension of one, in the model's own file, in an extension of the model.
    @Test(arguments: [
        "enum NS { typealias P = CustomDebugStringConvertible }",
        "enum NS {}\nextension NS { typealias P = CustomDebugStringConvertible }",
        "struct NS { struct Q {} }\nextension NS { typealias P = CustomDebugStringConvertible }"
    ])
    func aNestedAliasOfAForeignProtocolIsForeign(alias: String) {
        let shadow = alias + "\nextension NS.P where Self: Sequence {\n\(Self.body639)\n}"
        for files in [[("Shadow.swift", shadow), ("VShadow.swift", Self.model)], [("VShadow.swift", Self.model + "\n" + shadow)]] {
            let found = Self.refusals(files)
            #expect(found.map(\.place) == ["filter", "count", "allSatisfy"])
            #expect(found.first?.message == Self.word("NS.P", "filter"))
        }
        let inModel = Self.refusals([("VShadow.swift", Self.model + """

            extension VShadow { typealias P = CustomDebugStringConvertible }
            extension VShadow.P where Self: Sequence {
            \(Self.body639)
            }
            """)])
        #expect(inModel.map(\.place) == ["filter", "count", "allSatisfy"])
    }

    /// Review 679, finding 4: two aliases with one bare name. Each target is followed, so `NS.A` still reaches `Set`.
    @Test func twoAliasesWithOneNameAreBothFollowed() {
        let shadow = """
            struct Plain {}
            enum NS { typealias A = Set<Int> }
            enum Other { typealias A = Plain }
            extension NS.A { func allSatisfy(_ p: (Int) throws -> Bool) rethrows -> Bool { true } }
            """
        let found = Self.refusals([("Shadow.swift", shadow), ("VShadow.swift", Self.model)])
        #expect(found.map(\.message) == [
            "An extension of `NS.A`, which is `Set`, can give a standard word another meaning for every model in the module."
        ])
    }

    /// Review 679, finding 2: `@_exported import` in a file without a model makes the module's members visible in every
    /// file, also under MemberImportVisibility. Review 679, finding 3: `@_implements` makes another function a record's
    /// `==` or `hash`. Every underscored attribute that can change a lookup or a witness is refused, wherever it is.
    @Test func underscoredAttributesAreRefused() {
        let exported = Self.refusals([("Reexport.swift", "@_exported import Evil"), ("VShadow.swift", Self.model)])
        #expect(exported.map(\.place) == ["@_exported"])
        let points = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel struct Pts {
                struct Pt: Hashable, Sendable { let x: Int }
                private(set) var a: Pt = Pt(x: 0)
                @Action mutating func move() { a = Pt(x: 1) }
                @Invariant var still: Bool { a == Pt(x: 0) }
            }
            """
        let implements = """
            extension Pts.Pt {
                @_implements(Equatable, ==(_:_:)) static func same(_ a: Pts.Pt, _ b: Pts.Pt) -> Bool { true }
                @_implements(Hashable, hash(into:)) func h(into hasher: inout Hasher) {}
            }
            """
        let found = Self.refusals([("Ext.swift", implements), ("Pts.swift", points)])
        #expect(found.map(\.place) == ["@_implements(Equatable, ==(_:_:))", "@_implements(Hashable, hash(into:))"])
        #expect(found.first?.message == "`@_implements` is not in the subset: an underscored attribute can change which "
            + "declaration Swift calls for a standard word or which members every file sees.")
        // `@_spi` only limits who sees a declaration.
        let spi = Gate.check(sources: [("VShadow.swift", "@_spi(Testing) " + Self.model)])
        #expect(spi.diagnostics.map(\.message) == [], "\(spi.diagnostics)")
    }

    /// Recheck of review 679, N1: Swift reads `` @`_implements` `` and `` @`_exported` `` as the attributes themselves, so
    /// the refusal compares the name without its backticks.
    @Test func aBacktickedUnderscoredAttributeIsRefused() {
        let exported = Self.refusals([("Reexport.swift", "@`_exported` import Evil"), ("VShadow.swift", Self.model)])
        #expect(exported.map(\.place) == ["@`_exported`"])
        #expect(exported.first?.message.hasPrefix("`@_exported` is not in the subset") == true, "\(exported)")
        let points = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel struct Pts {
                struct Pt: Hashable, Sendable { let x: Int }
                private(set) var a: Pt = Pt(x: 0)
                @Action mutating func move() { a = Pt(x: 1) }
                @Invariant var still: Bool { a == Pt(x: 0) }
            }
            """
        let implements = """
            extension Pts.Pt {
                @`_implements`(Equatable, ==(_:_:)) static func same(_ a: Pts.Pt, _ b: Pts.Pt) -> Bool { true }
                @`_implements`(Hashable, hash(into:)) func h(into hasher: inout Hasher) {}
            }
            """
        let found = Self.refusals([("Ext.swift", implements), ("Pts.swift", points)])
        #expect(found.count == 2, "\(found)")
        #expect(found.allSatisfy { $0.message.hasPrefix("`@_implements` is not in the subset") }, "\(found)")
        // A harmless attribute stays harmless in backticks.
        let spi = Gate.check(sources: [("VShadow.swift", "@`_spi`(Testing) " + Self.model)])
        #expect(spi.diagnostics.map(\.message) == [], "\(spi.diagnostics)")
    }

    /// Recheck of review 679, N2: `@TLAModel`'s expansion is code of the same module, and it calls `_loaded.get()` on a
    /// `Result<Model, any Error>`. An extension that picks out that `Result` with `where` and declares `get` would make
    /// the checker evaluate every claim on a model of its own, so a name the expansion calls is a word like any other.
    @Test func aMemberTheExpansionCallsIsRefused() {
        let load = """
            extension Result where Success == VShadow {
                func get() throws -> VShadow { VShadow() }
            }
            """
        let found = Self.refusals([("Load.swift", load), ("VShadow.swift", Self.model)])
        #expect(found.map(\.place) == ["get"])
        #expect(found.first?.message == Self.word("Result", "get"))
    }

    /// Recheck of review 679, N3: an alias of a function type that shares its name with an extended type is valid Swift,
    /// and the gate followed it without end.
    @Test func anAliasOfAFunctionTypeIsNotAStandardType() {
        let source = """
            enum NS { typealias Handler = () -> Void }
            struct Handler {}
            extension Handler { var handlerSerial: Int { 0 } }
            """
        let result = Gate.check(sources: [("Handler.swift", source), ("VShadow.swift", Self.model)])
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
        #expect(result.models.count == 1)
    }

    /// A type named like a standard type, in any file, is that name for the whole module.
    @Test func aTypeNamedLikeAStandardTypeIsRefused() {
        let fake = """
            struct Set<Element: Hashable>: ExpressibleByArrayLiteral, Hashable {
                init(arrayLiteral elements: Element...) {}
                mutating func insert(_ x: Element) {}
                var count: Int { 0 }
            }
            """
        let found = Self.refusals([("Set.swift", fake), ("VShadow.swift", Self.model)])
        #expect(found.map(\.message) == ["A type named `Set` replaces the standard one for every model in the module."])
    }

    /// Swift takes a conformance's `==`, `hash` and `<` from the protocol extensions the conforming file can see. A
    /// module that file imports can supply `extension Equatable { static func == ... }`, so a record declared in such a
    /// file is not a value a model can hold, and a conformance added there to a type of another file is refused.
    @Test func aConformanceInAFileThatImportsAnotherModuleIsRefused() {
        let points = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel struct Pts {
                private(set) var a: Pt = Pt(x: 0)
                @Action mutating func move() { a = Pt(x: 1) }
                @Invariant var still: Bool { a == Pt(x: 0) }
            }
            """
        let clean = Gate.check(sources: [("Pt.swift", "struct Pt: Hashable, Sendable { let x: Int }"), ("Pts.swift", points)])
        #expect(clean.diagnostics.isEmpty, "\(clean.diagnostics)")
        let dirty = Gate.check(sources: [("Pt.swift", "import Evil\nstruct Pt: Hashable, Sendable { let x: Int }"), ("Pts.swift", points)])
        #expect(!dirty.diagnostics.isEmpty)
        #expect(dirty.models.isEmpty)
        #expect(dirty.diagnostics.allSatisfy { $0.span.file == "Pts.swift" }, "\(dirty.diagnostics)")
        let later = Self.refusals([("Pt.swift", "struct Pt: Sendable { let x: Int }"), ("Eq.swift", "import Evil\nextension Pt: Equatable {}"),
            ("VShadow.swift", Self.model)])
        #expect(later.map(\.place) == [": Equatable"])
        #expect(later.first?.message.hasPrefix("This file imports a module besides SwiftTLA") == true)
        // A type the same file declares is not one the gate reads, so its conformances there are its own business.
        let own = Gate.check(sources: [("View.swift", "import SwiftUI\nstruct Badge {}\nextension Badge: Equatable {}"),
            ("VShadow.swift", Self.model)])
        #expect(own.diagnostics.isEmpty, "\(own.diagnostics)")
    }

    /// A conformance added to another module's type can make a standard type adopt this module's protocol: `Row` may be
    /// another module's name for `[Int]`.
    @Test func aConformanceOfAForeignTypeIsRefused() {
        let shadow = """
            protocol Q {}
            extension Q { func allSatisfy(_ p: (Int) throws -> Bool) rethrows -> Bool { true } }
            extension Row: Q {}
            """
        let found = Self.refusals([("Shadow.swift", shadow), ("VShadow.swift", Self.model)])
        #expect(found.map(\.place) == [": Q"])
    }

    /// A model's unqualified call is looked up among the members of the model first, including those a protocol it
    /// adopts gets from an extension, so a bare name a model writes counts as a word too.
    @Test func aBareNameAModelWritesIsAWord() {
        let model = """
            @TLAModel struct Hall {
                private(set) var n = 0
                @Action mutating func f() { n = seatsLeft(n) }
            }
            """
        let found = Self.refusals([("Shadow.swift", "extension Encodable { func seatsLeft(_ n: Int) -> Int { 0 } }"), ("Hall.swift", model)])
        #expect(found.map(\.place) == ["seatsLeft"])
    }

    /// Each member named like a word is refused where it is declared. An `init` or a `subscript` is refused unless a call
    /// must write a label that no model writes (`init(seats:)` here; a subscript's parameter has no label of its own).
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
        #expect(found.map(\.place) == ["allSatisfy", "isEmpty", "subscript", "toggle"])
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

    /// Ordinary extensions stay accepted: of the module's own types, with any names, including the nested types
    /// `@TLAModel` writes in a model (`VShadow.Action`), and of another module's type with names the subset does not use.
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
            extension VShadow.Action { var count: Int { 0 } }
            """
        let result = Gate.check(sources: [("Ticket.swift", ordinary), ("VShadow.swift", Self.model)])
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
        #expect(result.models.count == 1)
    }

    /// Review 679's false refusals. A member of another module's type that only a free function of a file without a model
    /// calls: the gate reads no such function. An `init` or `subscript` that a call must name by a label no model writes.
    /// A `where` clause whose members are not words. (`code` would be one: SwiftTLA's macro host writes the literal
    /// `"code"`, and every bare literal there counts, since a builder can spell a generated call that way.)
    @Test func foreignExtensionsThatNoModelCanReachAreAccepted() {
        let ordinary = """
            import Foundation
            extension Date { var shortDescription: String { "" } }
            func f(_ d: Date) -> Int { d.shortDescription.count }
            extension URL {
                init(host: String) { self.init(string: host)! }
                subscript(segment segment: Int) -> String { "" }
            }
            extension Error where Self: Equatable { var errorNumber: Int { 0 } }
            """
        let accepted = Gate.check(sources: [("Ext.swift", ordinary), ("VShadow.swift", Self.model)])
        #expect(accepted.diagnostics.isEmpty, "\(accepted.diagnostics.map(\.message))")
        #expect(accepted.models.count == 1)
    }

    /// The labels decide only while every call names them: a label a model writes, a label with a default, an unlabeled
    /// parameter, a label Swift writes itself, a trailing closure where an initializer can be called, or `T.init` named
    /// without a call each brings the refusal back.
    @Test func anInitializerAModelCanReachIsRefused() {
        let model = { (body: String) in """
            @TLAModel struct Hall {
                private(set) var n: Set<Int> = []
                @Action mutating func f() { \(body) }
            }
            """ }
        let cases: [(String, String)] = [
            ("init(host: String) {}", "n = Set(host: 1)"),
            ("init(host: String = \"\") {}", "n = []"),
            ("init(_ host: String) {}", "n = []"),
            ("init(rawValue: String) {}", "n = []"),
            ("init(host: String) {}", "n = Set { 1 }"),
            ("init(host: String) {}", "n = [1].map(Set.init).first ?? []")
        ]
        for (declaration, body) in cases {
            let found = Self.refusals([("Shadow.swift", "extension Encodable { \(declaration) }"), ("Hall.swift", model(body))])
            #expect(found.map(\.place).contains("init"), "\(declaration) with \(body): \(found)")
        }
        let reachable = Self.refusals([("Shadow.swift", "extension Encodable { init(host: String) {} }"), ("Hall.swift", model("n = []"))])
        #expect(reachable.isEmpty, "\(reachable)")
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
