// Different smokers compete for the ingredients they need to start smoking.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/CigaretteSmokers/CigaretteSmokers.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/CigaretteSmokers/CigaretteSmokers.tla.
@TLAModel
package enum CigaretteSmokersModel {
    package enum Ingredient: String, CaseIterable, FiniteTLAValueDomain {
        case matches, paper, tobacco
        case apMatches = "matches_OF_INGREDIENT"
        case apPaper = "paper_OF_INGREDIENT"
        case apTobacco = "tobacco_OF_INGREDIENT"

        package static var defaultValue: Self { .matches }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue {
            switch self {
            case .matches, .paper, .tobacco: .constant(rawValue)
            case .apMatches, .apPaper, .apTobacco: .string(rawValue)
            }
        }
    }

    package struct Smoker: Hashable, Sendable {
        package let smoking: Bool
    }

    package enum Step: String, CaseIterable { case startSmoking, stopSmoking }

    package static var spec: TLASpec {
        #spec("CigaretteSmokers") { scope in
            Extends(.integers, .finiteSets)
            let Ingredients = scope.parameter(as: Set<Ingredient>.self, in: Set<Set<Ingredient>>([
                Set<Ingredient>([.matches, .paper, .tobacco]),
                Set<Ingredient>([.apMatches, .apPaper, .apTobacco])
            ]))
            let Offers = scope.parameter(as: Set<Set<Ingredient>>.self,
                in: Set<Set<Set<Ingredient>>>([
                    Set<Set<Ingredient>>([
                        Set<Ingredient>([.matches, .paper]),
                        Set<Ingredient>([.matches, .tobacco]),
                        Set<Ingredient>([.paper, .tobacco])
                    ]),
                    Set<Set<Ingredient>>([
                        Set<Ingredient>([.apMatches, .apPaper]),
                        Set<Ingredient>([.apMatches, .apTobacco]),
                        Set<Ingredient>([.apPaper, .apTobacco])
                    ])
                ]))
            Assume(Offers.isSubset(of: Subsets(of: Ingredients))
                && Offers.allSatisfy { offer in
                    offer.count == Ingredients.count - 1
                })

            let smokers = scope.sharedVar(initial: Dictionary<Ingredient, Smoker>.mapping(over: Ingredients) { _ in
                Smoker.expression(smoking: false)
            })
            let dealer = scope.sharedVar(initiallyIn: Offers)

            Do(Step.startSmoking, when: !dealer.isEmpty) {
                smokers.set(
                    Dictionary<Ingredient, Smoker>.mapping(over: Ingredients) { ingredient in
                        Smoker.expression(smoking:
                            Set<Ingredient>([]).inserting(ingredient.expr).union(dealer) == Ingredients)
                    }
                )
                dealer.set(Set<Ingredient>([]))
            }
            Do(Step.stopSmoking, when: dealer.isEmpty) {
                Let(Select(from: Ingredients) { ingredient in
                    smokers[ingredient].smoking && Ingredients.allSatisfy { other in
                        !smokers[other].smoking || other == ingredient
                    }
                }) { ingredient in
                    smokers[ingredient].smoking.set(false)
                }
                With(Offers) { offer in
                    dealer.set(offer)
                }
            }

            Invariant("TypeOK") {
                Functions(from: Ingredients, to: SetExpr<Smoker>.literal(
                    Smoker(smoking: false), Smoker(smoking: true))).contains(smokers)
                    && (Offers.contains(dealer) || dealer.isEmpty)
            }
            Invariant("AtMostOne") {
                Ingredients.filter { ingredient in smokers[ingredient].smoking }.count <= 1
            }
        }
    }
}

package enum CigaretteSmokersChecks {
    package typealias Run = CigaretteSmokersModel.Machine.ValidationScenario

    package static var cigaretteSmokers: Run {
        get throws {
            try .run("CigaretteSmokers",
                     configuration: .init(Ingredients: [.matches, .paper, .tobacco], Offers: [[.matches, .paper], [.matches, .tobacco], [.paper, .tobacco]]),
                     checking: [.TypeOK, .AtMostOne])
        }
    }

    package static var apCigaretteSmokers: Run {
        get throws {
            try .run("APCigaretteSmokers",
                     configuration: .init(Ingredients: [.apMatches, .apPaper, .apTobacco], Offers: [[.apMatches, .apPaper], [.apMatches, .apTobacco], [.apPaper, .apTobacco]]),
                     checking: [.TypeOK, .AtMostOne])
        }
    }

    package static var scenarios: [Run] { get throws { try [cigaretteSmokers, apCigaretteSmokers] } }
}
