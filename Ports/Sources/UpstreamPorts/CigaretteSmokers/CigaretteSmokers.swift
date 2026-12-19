// Different smokers compete for the ingredients they need to start smoking.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/CigaretteSmokers/CigaretteSmokers.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/CigaretteSmokers/CigaretteSmokers.tla.
@TLAModel
package struct CigaretteSmokersModel {
    package enum Ingredient: String, CaseIterable {
        case matches, paper, tobacco
        case apMatches = "matches_OF_INGREDIENT"
        case apPaper = "paper_OF_INGREDIENT"
        case apTobacco = "tobacco_OF_INGREDIENT"

        package var tlaValue: TLAValue {
            switch self {
            case .matches, .paper, .tobacco: .constant(rawValue)
            case .apMatches, .apPaper, .apTobacco: .string(rawValue)
            }
        }
    }

    package struct Smoker: Hashable, Sendable {
        package var smoking: Bool
    }

    @TLAName("Ingredients") package let ingredients: Set<Ingredient>
    @TLAName("Offers") package let offers: Set<Set<Ingredient>>

    private(set) package var smokers: [Ingredient: Smoker]
    @TLAName("dealer") private(set) package var offered: Set<Ingredient>

    init(ingredients: Set<Ingredient>, offers: Set<Set<Ingredient>>) {
        self.ingredients = ingredients
        self.offers = offers
        smokers = Dictionary(uniqueKeysWithValues: ingredients.map { ingredient in (ingredient, Smoker(smoking: false)) })
        offered = #anyOf(offers)
    }

    @Action mutating func startSmoking() throws {
        try #when(!offered.isEmpty)
        smokers = Dictionary(uniqueKeysWithValues: ingredients.map { ingredient in
            (ingredient, Smoker(smoking: Set([ingredient]).union(offered) == ingredients))
        })
        offered = []
    }

    @Action mutating func stopSmoking() throws {
        try #when(offered.isEmpty)
        let ingredient = #choose(from: ingredients) { ingredient in
            smokers[ingredient]!.smoking && ingredients.allSatisfy { other in !smokers[other]!.smoking || other == ingredient }
        }
        let offer = try #oneOf(offers)
        smokers[ingredient]!.smoking = false
        offered = offer
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(smokers.keys) == ingredients
            && ingredients.allSatisfy { ingredient in Set([Smoker(smoking: false), Smoker(smoking: true)]).contains(smokers[ingredient]!) }
            && (offers.contains(offered) || offered.isEmpty)
    }

    @TLAName("AtMostOne") @Invariant var atMostOne: Bool {
        ingredients.filter { ingredient in smokers[ingredient]!.smoking }.count <= 1
    }
}

package enum CigaretteSmokersChecks {
    package typealias Run = CigaretteSmokersModel.Machine.ValidationScenario

    package static let cigaretteSmokers = Run.run("CigaretteSmokers",
        configuration: .init(ingredients: [.matches, .paper, .tobacco], offers: [[.matches, .paper], [.matches, .tobacco], [.paper, .tobacco]]),
        checking: [.TypeOK, .AtMostOne])

    package static let apCigaretteSmokers = Run.run("APCigaretteSmokers",
        configuration: .init(ingredients: [.apMatches, .apPaper, .apTobacco], offers: [[.apMatches, .apPaper], [.apMatches, .apTobacco], [.apPaper, .apTobacco]]),
        checking: [.TypeOK, .AtMostOne])

    package static let twoIngredients = Run.run("TwoIngredients",
        configuration: .init(ingredients: [.paper, .matches], offers: [[.paper], [.matches]]),
        checking: [.TypeOK, .AtMostOne])

    package static let scenarios = [cigaretteSmokers, apCigaretteSmokers, twoIngredients]
}
