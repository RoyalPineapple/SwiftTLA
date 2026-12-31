import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct LeftCounter {
    @TLAModel
    package struct Counter {
        fileprivate(set) package var value = 0
        @Action mutating func reset() { value = 0 }
    }

    @Owned private(set) package var counter = Counter()
    @Action mutating func reset() { counter.reset() }
}

@TLAModel
package struct RightCounter {
    @TLAModel
    package struct Counter {
        fileprivate(set) package var value = 0
        @Action mutating func reset() { value = 0 }
    }

    @Owned private(set) package var counter = Counter()
    @Action mutating func reset() { counter.reset() }
}

package enum CounterScope {
    @TLAModel
    fileprivate struct Overnight {
        @Owned private(set) var counter = RecordedCounter()
        @Action mutating func advance() throws { try counter.advance() }
    }

    @TLAModel
    package struct Counter {
        private(set) package var value = 0
        @Action mutating func reset() { value = 0 }
    }
}

extension CounterScope {
    package static var privateHolderReduction: String {
        let checked: _ModelReduction<Overnight> = Overnight._swiftTLAReduction
        return checked.declaration.name
    }
}
