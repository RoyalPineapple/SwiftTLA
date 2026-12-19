import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum CoffeeCanChecks {
    package typealias Run = PortCheck<CoffeeCanModel.Machine>

    private static func fair(maximumBeans: Int) -> Run {
        .init("CoffeeCan\(maximumBeans)Beans", configuration: .init(maximumBeans: maximumBeans),
                 checking: [.TypeInvariant, .MonotonicDecrease, .EventuallyTerminates, .LoopInvariant, .TerminationHypothesis])
    }

    package static let twoBeans = Run("TwoBeans", configuration: .init(maximumBeans: 2), checking: [.TypeInvariant])

    package static let ap = Run("APCoffeeCan", configuration: .init(maximumBeans: 5), checking: [.TypeInvariant])

    package static let scenarios = [fair(maximumBeans: 100), fair(maximumBeans: 1000), fair(maximumBeans: 3000), twoBeans, ap]
}
