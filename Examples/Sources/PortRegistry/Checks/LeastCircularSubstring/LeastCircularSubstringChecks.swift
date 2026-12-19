import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum LeastCircularSubstringChecks {
    package typealias Run = PortCheck<LeastCircularSubstringModel.Machine>

    package static let small = run("Small", alphabetSize: 2, maximumLength: 6)
    package static let medium = run("Medium", alphabetSize: 3, maximumLength: 8)
    package static let scenarios = [small, medium]

    private static func run(_ name: String, alphabetSize: Int, maximumLength: Int) -> Run {
        .init(name, configuration: .init(alphabetSize: alphabetSize, maximumLength: maximumLength),
             checking: [.TypeInvariant, .Correctness])
    }
}
