import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum CigaretteSmokersChecks {
    package typealias Run = PortCheck<CigaretteSmokersModel.Machine>

    package static let cigaretteSmokers = Run("CigaretteSmokers",
        configuration: .init(ingredients: [.matches, .paper, .tobacco], offers: [[.matches, .paper], [.matches, .tobacco], [.paper, .tobacco]]),
        checking: [.TypeOK, .AtMostOne])

    package static let apCigaretteSmokers = Run("APCigaretteSmokers",
        configuration: .init(ingredients: [.apMatches, .apPaper, .apTobacco], offers: [[.apMatches, .apPaper], [.apMatches, .apTobacco], [.apPaper, .apTobacco]]),
        checking: [.TypeOK, .AtMostOne])

    package static let twoIngredients = Run("TwoIngredients",
        configuration: .init(ingredients: [.paper, .matches], offers: [[.paper], [.matches]]),
        checking: [.TypeOK, .AtMostOne])

    package static let scenarios = [cigaretteSmokers, apCigaretteSmokers, twoIngredients]
}
