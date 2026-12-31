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
struct ProductInspector {
    @Owned private(set) var signal = ProductSignal()
    private(set) var inspected = false
    private(set) var result = 0

    @Action mutating func inspect() throws {
        try #when(isEnabled(.action(.pick)))
        inspected = true
    }

    @Outputs(of: \Self.signal)
    private mutating func read(_ output: ProductSignal.Output) {
        switch output {
        case .measured(let value): result = value
        }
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

@TLAModel
struct ProductPair {
    @Outputs enum Output: Hashable, Sendable { case measured(value: Int) }
    private(set) var sent = false

    @Process private static func run() async throws { try await publish() }

    @Step private mutating func publish() {
        sent = true
        outputs.measured(value: 1)
        outputs.measured(value: 3)
    }
}

@TLAModel
struct ProductPairHolder {
    @Owned private(set) var signal = ProductPair()
    @Linked(capacity: 2) var sink = ProductSink()
    private(set) var result = 0

    @Outputs(of: \Self.signal)
    private mutating func read(_ output: ProductPair.Output) throws {
        switch output {
        case .measured(let value):
            let extra = try #oneOf(0...1)
            result = 10 * result + value + extra
            try $sink.send(.ping)
        }
    }
}
