// A claim about moves: the counter only goes up, and its move from 3 back to 0 breaks that.
@TLAModel struct Restart {
    private(set) var nowServing = 0

    @Action mutating func callNext() {
        if nowServing == 3 {
            nowServing = 0
        } else {
            nowServing += 1
        }
    }

    @Invariant var servesInOrder: Bool { nowServing >= previous.nowServing }
}
