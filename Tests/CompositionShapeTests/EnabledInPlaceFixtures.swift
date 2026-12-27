import SwiftTLA
import SwiftTLAMacros

/// `step` asks whether `open` could run before it writes anything. Asking after a write is a compile error.
@TLAModel
struct AsksAboutOpening {
    private(set) var opened = false
    private(set) var count = 0

    @Action mutating func open() throws {
        try #when(!opened)
        opened = true
    }

    @Action mutating func step() throws {
        try #when(!isEnabled(.action(.open)) && count < 3)
        count += 1
    }
}

@TLAModel
struct WaitsForOpening {
    private(set) var ready = false
    private(set) var count = 0

    @Action mutating func open() throws {
        try #when(!ready)
        ready = true
    }

    @Process private static func run() async throws {
        while true { try await move() }
    }

    @Step private mutating func move() throws {
        try #when(!isEnabled(.action(.open)) && count < 2)
        count += 1
    }
}

@TLAModel
struct OpeningHolder {
    @Owned private(set) var child = OS_Gate()
    private(set) var started = false
    private(set) var cancelled = false

    @Action mutating func prepare() throws { try child.open() }

    @Action mutating func begin() throws {
        try #when(!started)
        started = true
    }

    @Action mutating func cancel() throws {
        let allowed = try #oneOf([started])
        try #when(allowed && !cancelled)
        cancelled = true
    }
}
