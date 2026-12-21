
@TLAModel
struct MeterOwner {
    let factor: Int
    @Linked(capacity: 3) var service: MeterService

    init(factor: Int) {
        self.factor = factor
        service = MeterService(factor: factor)
    }
}
