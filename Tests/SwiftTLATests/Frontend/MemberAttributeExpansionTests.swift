import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLAModelExpansion
import Testing

struct MemberAttributeExpansionTests {
    private struct Host: ModelExpansion {
        static var linked: [any TLALinked.Type] { standardLinkedDeclarations }
    }

    private func model(_ source: String) throws -> StructDeclSyntax {
        let file = Parser.parse(source: source)
        try #require(!file.hasError)
        return try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
    }

    private func member(_ name: String, in model: StructDeclSyntax) throws -> StructDeclSyntax {
        try #require(model.memberBlock.members.compactMap {
            $0.decl.as(StructDeclSyntax.self)
        }.first { $0.name.text == name })
    }

    private func attributes(
        of member: StructDeclSyntax, in model: StructDeclSyntax
    ) throws -> [String] {
        let mark = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let attributes = try Host.expansion(of: mark, attachedTo: model,
            providingAttributesFor: member, in: context)
        #expect(context.diagnostics.isEmpty)
        return attributes.map(\.trimmedDescription)
    }

    @Test(arguments: [
        ("""
        private(set) var reading = Reading(value: 0)
        @Action mutating func increase() { reading.value += 1 }
        """, ["@_TLARecordValue"]),
        ("""
        private(set) var reading = Reading(value: 0)
        @Outputs(of: \\Self.source)
        private mutating func receive(_ notice: CallbackNotice) {
            switch notice {
            case .changed: reading.value += 1
            }
        }
        """, ["@_TLARecordValue"]),
        ("", []),
        ("""
        @Outputs(of: \\Self.source)
        private mutating func receive(_ notice: CallbackNotice) {
            switch notice {
            case .changed: break
            }
        }
        """, []),
    ] as [(String, [String])])
    func aSystemAddsValueConformanceOnlyForItsOwnModel(own: String, expected: [String]) throws {
        let owner = try model("""
            @Outputs enum CallbackNotice { case changed }

            @TLAModel struct MemberAttributeOwner {
                @TLAModel(outputs: CallbackNotice.self)
                struct Source {
                    private(set) var count = 0

                    @Action mutating func advance() {
                        count += 1
                        outputs.changed()
                    }
                }

                struct Reading: Hashable {
                    var value: Int
                }

                @Owned private(set) var source = Source()
                \(own)
            }
            """)
        let nested = try member("Source", in: owner)
        let record = try member("Reading", in: owner)
        #expect(try attributes(of: nested, in: owner).isEmpty)
        #expect(try attributes(of: record, in: owner) == expected)
    }

    @Test func aNestedModelOwnsItsConformanceEvenInAnUnwiredParent() throws {
        let owner = try model("""
            @TLAModel struct PlainAttributeOwner {
                @TLAModel struct Child {
                    private(set) var count = 0

                    @Action mutating func increase() { count += 1 }
                }

                struct Reading: Hashable {
                    var value: Int
                }

                private(set) var reading = Reading(value: 0)

                @Action mutating func increase() { reading.value += 1 }
            }
            """)
        let nested = try member("Child", in: owner)
        let record = try member("Reading", in: owner)
        #expect(try attributes(of: nested, in: owner).isEmpty)
        #expect(try attributes(of: record, in: owner) == ["@_TLARecordValue"])
    }

    @Test func aGenericPlaceholderAndAnExistingValueConformanceAreUntouched() throws {
        let owner = try model("""
            @TLAModel struct GenericAttributeOwner<Key: TLAKey> {
                struct Reading: Hashable {
                    var value: Int
                }

                struct ExistingValue: RawRepresentable, Hashable, TLAValueType {
                    let rawValue: Int
                    static var defaultValue: Self { Self(rawValue: 0) }
                    static var formalValueShape: FormalValueShape { .integer }
                }

                let population: Set<Key>
                private(set) var reading = Reading(value: 0)

                @Action mutating func increase() { reading.value += 1 }
            }
            """)
        // The compiler can present a generic parameter as a synthetic struct.
        let placeholder = try model("struct Key {}")
        let record = try member("Reading", in: owner)
        let existing = try member("ExistingValue", in: owner)
        #expect(try attributes(of: placeholder, in: owner).isEmpty)
        #expect(try attributes(of: existing, in: owner).isEmpty)
        #expect(try attributes(of: record, in: owner) == ["@_TLARecordValue"])
    }
}
