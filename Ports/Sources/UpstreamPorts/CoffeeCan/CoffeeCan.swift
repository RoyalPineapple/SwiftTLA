// Removing two beans and replacing them according to their colors constrains the color of the
// final bean.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/CoffeeCan/CoffeeCan.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAModel(named: "CoffeeCan")
package struct CoffeeCanModel {
    package struct Can: Hashable, Sendable {
        package var black: Int
        package var white: Int
    }

    @TLAName("MaxBeanCount") package let maximumBeans: Int
    private(set) package var can: Can

    var beanCount: Int { can.black + can.white }

    init(maximumBeans: Int) {
        self.maximumBeans = maximumBeans
        can = anyOf(Self.validCans(maximumBeans))
    }

    static func validCans(_ maximum: Int) -> Set<Can> {
        Set((0...maximum).flatMap { black in
            (0...maximum).map { white in Can(black: black, white: white) }
        }).filter { can in
            (1...maximum).contains(can.black + can.white)
        }
    }

    @Assumption var enoughBeans: Bool { maximumBeans >= 1 }

    @TLAName("PickSameColorWhite") @Action mutating func pickSameColorWhite() throws {
        try require(beanCount > 1 && can.white >= 2)
        can.black += 1
        can.white -= 2
    }

    @TLAName("PickSameColorBlack") @Action mutating func pickSameColorBlack() throws {
        try require(beanCount > 1 && can.black >= 2)
        can.black -= 1
    }

    @TLAName("PickDifferentColor") @Action mutating func pickDifferentColor() throws {
        try require(beanCount > 1 && can.black >= 1 && can.white >= 1)
        can.black -= 1
    }

    @TLAName("Termination") @Action mutating func termination() throws {
        try require(beanCount == 1)
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        can.black >= 0 && can.black <= maximumBeans && can.white >= 0 && can.white <= maximumBeans
    }

    @TLAName("MonotonicDecrease") @Temporal var monotonicDecrease: TemporalProperty {
        .alwaysStep(on: can) { before, after in after.black + after.white < before.black + before.white }
    }

    @TLAName("EventuallyTerminates") @Temporal var eventuallyTerminates: TemporalProperty {
        .eventually(isEnabled(.action(.termination)))
    }

    @TLAName("LoopInvariant") @Temporal var loopInvariant: TemporalProperty {
        .alwaysStep(on: can) { before, after in (before.white % 2 == 0) == (after.white % 2 == 0) }
    }

    @TLAName("TerminationHypothesis") @Temporal var terminationHypothesis: TemporalProperty {
        .conditional(can.white % 2 == 0,
            then: .eventually(can.black == 1 && can.white == 0),
            else: .eventually(can.black == 0 && can.white == 1))
    }
}

package enum CoffeeCanChecks {
    package typealias Run = CoffeeCanModel.Machine.ValidationScenario

    private static func fair(maximumBeans: Int) -> Run {
        .run("CoffeeCan\(maximumBeans)Beans", configuration: .init(maximumBeans: maximumBeans),
                 checking: [.TypeInvariant, .MonotonicDecrease, .EventuallyTerminates, .LoopInvariant, .TerminationHypothesis])
    }

    package static let twoBeans = Run.run("TwoBeans", configuration: .init(maximumBeans: 2), checking: [.TypeInvariant])

    package static let ap = Run.run("APCoffeeCan", configuration: .init(maximumBeans: 5), checking: [.TypeInvariant])

    package static let scenarios = [fair(maximumBeans: 100), fair(maximumBeans: 1000), fair(maximumBeans: 3000), twoBeans, ap]
}
