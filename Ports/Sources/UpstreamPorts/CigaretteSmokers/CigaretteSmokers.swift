// Different smokers compete for the ingredients they need to start smoking.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/CigaretteSmokers/CigaretteSmokers.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/CigaretteSmokers/CigaretteSmokers.tla.
@TLAModel
package enum CigaretteSmokersModel {
    package enum Ingredient: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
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

    package struct Smoker: Hashable, Sendable, FormalCollectionElement {
        package let smoking: Bool
    }

    package struct Configuration {
        @TLAName("Ingredients") package let ingredients: FormalSet<Ingredient>
        @TLAName("Offers") package let offers: FormalSet<FormalSet<Ingredient>>
    }

    package struct State {
        package var smokers: FormalDictionary<Ingredient, Smoker>
        @TLAName("dealer") package var offered: FormalSet<Ingredient>
    }

    package enum Action: String, CaseIterable, Sendable { case startSmoking, stopSmoking }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "CigaretteSmokers") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let ingredients = config.ingredients
            let offers = config.offers
            Assume(offers.isSubset(of: Subsets(of: ingredients))
                && offers.allSatisfy { offer in
                    offer.count == ingredients.count - 1
                })

            let state = State.initially(in: scope,
                smokers: .value(FormalDictionary<Ingredient, Smoker>.mapping(over: ingredients) { _ in
                    Smoker.expression(smoking: false)
                }),
                offered: .oneOf(offers))

            Do(Action.startSmoking, when: !state.offered.isEmpty) {
                state.smokers.set(
                    FormalDictionary<Ingredient, Smoker>.mapping(over: ingredients) { ingredient in
                        Smoker.expression(smoking:
                            FormalSet<Ingredient>().inserting(ingredient.expr).union(state.offered) == ingredients)
                    }
                )
                state.offered.set(FormalSet<Ingredient>())
            }
            Do(Action.stopSmoking, when: state.offered.isEmpty) {
                Let(Select(from: ingredients) { ingredient in
                    state.smokers[ingredient].smoking && ingredients.allSatisfy { other in
                        !state.smokers[other].smoking || other == ingredient
                    }
                }) { ingredient in
                    state.smokers[ingredient].smoking.set(false)
                }
                With(offers) { offer in
                    state.offered.set(offer)
                }
            }

            Invariant("TypeOK") {
                Functions(from: ingredients, to: SetExpr<Smoker>.literal(
                    Smoker(smoking: false), Smoker(smoking: true))).contains(state.smokers)
                    && (offers.contains(state.offered) || state.offered.isEmpty)
            }
            Invariant("AtMostOne") {
                ingredients.filter { ingredient in state.smokers[ingredient].smoking }.count <= 1
            }
        }
    }
}

package enum CigaretteSmokersChecks {
    package typealias Run = CigaretteSmokersModel.Machine.ValidationScenario

    package static var cigaretteSmokers: Run {
        get throws {
            try .run("CigaretteSmokers",
                     configuration: .init(ingredients: [.matches, .paper, .tobacco], offers: [[.matches, .paper], [.matches, .tobacco], [.paper, .tobacco]]),
                     checking: [.TypeOK, .AtMostOne])
        }
    }

    package static var apCigaretteSmokers: Run {
        get throws {
            try .run("APCigaretteSmokers",
                     configuration: .init(ingredients: [.apMatches, .apPaper, .apTobacco], offers: [[.apMatches, .apPaper], [.apMatches, .apTobacco], [.apPaper, .apTobacco]]),
                     checking: [.TypeOK, .AtMostOne])
        }
    }

    package static let twoIngredients = Run.run("TwoIngredients",
        configuration: .init(ingredients: [.paper, .matches], offers: [[.paper], [.matches]]),
        checking: [.TypeOK, .AtMostOne])

    package static var scenarios: [Run] { get throws { try [cigaretteSmokers, apCigaretteSmokers, twoIngredients] } }
}
