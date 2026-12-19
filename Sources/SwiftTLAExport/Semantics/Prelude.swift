/// Definitions a module carries when it uses a Swift operation that TLA+ spells differently.
///
/// Swift's `/` rounds toward zero and `%` takes the sign of the dividend. TLA+'s `\div` rounds
/// down. The two agree on operands that are not negative, so the definitions divide absolute
/// values and put the sign back.
enum Prelude {
    static let absolute = TLAName("SwiftAbs")!
    static let quotient = TLAName("SwiftDiv")!
    static let remainder = TLAName("SwiftRem")!
    /// `nil`. It is a model value: the configuration sets it to itself, and TLC treats it as
    /// equal to nothing but itself.
    static let none = TLAName("None")!
    static let names = [absolute, quotient, remainder, none]

    static var declarations: [TLADeclaration] {
        let n = TLAName("n")!, a = TLAName("a")!, b = TLAName("b")!
        func negative(_ name: TLAName) -> TLA { .infix(.less, .name(name), .int(0)) }
        let magnitude = TLA.infix(.integerDivision, .call(absolute, [.name(a)]), .call(absolute, [.name(b)]))
        return [
            .define(absolute, parameters: [n], as: .ifThenElse(negative(n), .prefix(.negate, .name(n)), .name(n))),
            .define(
                quotient, parameters: [a, b],
                as: .ifThenElse(.infix(.equal, negative(a), negative(b)), magnitude, .prefix(.negate, magnitude))),
            .define(
                remainder, parameters: [a, b],
                as: .infix(.minus, .name(a), .infix(.times, .name(b), .call(quotient, [.name(a), .name(b)]))))
        ]
    }
}
