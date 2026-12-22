import SwiftTLA
import SwiftTLAMacros

@TLAName("TripleHistory") @TLAModel
struct TripleHistoryModel {
    private(set) var history: Triple<Int, Int, String> = Triple(first: 0, second: 0, third: "init")

    @Action mutating func record() {
        history = Triple(first: history.first + 1, second: history.second, third: "recorded")
    }
}

@TLAName("QuintupleValue") @TLAModel
struct QuintupleValueModel {
    private(set) var value: Quintuple<Int, Bool, String, Int, Bool> = Quintuple(first: 0, second: false, third: "open", fourth: 1, fifth: true)

    @Action mutating func advance() {
        value = Quintuple(first: value.first + 1, second: value.second, third: value.third,
            fourth: value.fourth + 1, fifth: value.fifth)
    }
}
