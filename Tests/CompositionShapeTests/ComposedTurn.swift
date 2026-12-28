import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProductSignal {
    @Outputs enum Output: Hashable, Sendable { case measured(value: Int) }
    private(set) var value = 0

    @Process private static func run() async throws { try await pick() }

    @Step private mutating func pick() throws {
        let digit = try #oneOf(0...2)
        try #when(digit > 0)
        value = digit
        outputs.measured(value: digit)
    }
}

@TLAModel
struct ProductSink {
    private(set) var seen = false
    @Action mutating func ping() { seen = true }
}

@TLAModel
struct ProductHolder {
    @Owned private(set) var signal = ProductSignal()
    @Linked var sink = ProductSink()
    private(set) var result = 0

    @Action mutating func notify() throws { try $sink.send(.ping) }

    @Outputs(of: \Self.signal)
    private mutating func read(_ output: ProductSignal.Output) throws {
        switch output {
        case .measured(let value):
            let units = try #oneOf(3...5)
            result = 10 * value + units
        }
    }
}
