
@TLAModel
struct BellOwner {
    @Linked var chime = Chime()
    @Linked var silent = Chime()

    @Action mutating func ring() throws {
        _ = "$silent"
        try $chime.send(.ring)
    }
}
