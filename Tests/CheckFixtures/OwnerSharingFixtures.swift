import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TicketPrinter {
    @Outputs enum Output: Hashable, Sendable { case digit(value: Int) }
    private(set) var code = 0

    @Action mutating func printTicket(@In(1...6) number: Int) {
        if number == 6 { outputs.digit(value: 1) } else { outputs.digit(value: 2) }
        if number == 3 { outputs.digit(value: 8) } else { outputs.digit(value: 9) }
        outputs.digit(value: 5)
        outputs.digit(value: 5)
        code = number
    }
}

@TLAModel
struct SharedTicketDesk {
    @Owned private(set) var north = TicketPrinter()
    @Owned private(set) var south = TicketPrinter()
    private(set) var tape = 0
    private(set) var seen = 0
    private(set) var receipt = 0

    @Action mutating func issue() throws {
        try #when(tape == 0)
        let route = try #oneOf(0...1)
        if route == 0 {
            let divisor = try #oneOf(0...2)
            try #when(divisor != 0)
            north.printTicket(number: 6 / divisor)
        } else {
            south.printTicket(number: 1)
        }
        receipt = seen + 113
    }

    @Invariant var deliveryFinished: Bool { tape == 0 || seen > 0 }

    @Outputs(of: \Self.north)
    private mutating func northPrinted(_ output: TicketPrinter.Output) {
        switch output {
        case .digit(let value):
            tape = tape * 10 + value
            seen = seen * 13 + north.code
        }
    }

    @Outputs(of: \Self.south)
    private mutating func southPrinted(_ output: TicketPrinter.Output) {
        switch output {
        case .digit(let value):
            tape = tape * 10 + value
            seen = seen * 13 + south.code
        }
    }
}

@TLAModel
struct CompetingCharges {
    private(set) var largest: Int = 9_223_372_036_854_775_807
    private(set) var divisor = 0
    private(set) var total = 0

    @Action mutating func charge() {
        if divisor == 0 {
            total = largest + 1
        } else {
            total = 1
        }
        total = total / divisor
    }
}

@TLAModel
struct ReceiptSource {
    @Outputs enum Output: Hashable, Sendable { case number(value: Int) }
    private(set) var code = 3
    private(set) var cells: [Int] = [8]

    @Action mutating func finish() {
        if code > 0 {
            if code == 3 {
                let prior = code
                outputs.number(value: prior)
            } else {
                outputs.number(value: cells[code])
            }
            outputs.number(value: 4)
        } else {
            outputs.number(value: 9)
        }
        code = 0
    }
}

@TLAModel
struct ReceiptBook {
    @Owned private(set) var source = ReceiptSource()
    private(set) var total = 0

    @Action mutating func collect() throws {
        try #when(total == 0)
        source.finish()
    }

    @Outputs(of: \Self.source)
    private mutating func record(_ output: ReceiptSource.Output) {
        switch output {
        case .number(let value):
            total = total * 10 + value + source.code
        }
    }

    @Invariant var ordered: Bool { total == 0 || (total == 34 && source.code == 0) }
}
