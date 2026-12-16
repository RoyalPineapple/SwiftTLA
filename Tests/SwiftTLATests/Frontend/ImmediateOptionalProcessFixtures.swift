import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ImmediateOptionalProcess {
    var choices = 0
    var total = 0

    @Process("ImmediateOptional")
    mutating func run() async {
        while let left = await choose() {
            if left {
                await takeLeft()
            } else {
                await takeRight()
            }
        }
        await finish()
    }

    mutating func choose() -> Bool? {
        choices += 1
        if choices == 1 {
            return .some(choices > 0)
        } else if choices == 2 {
            return choices < 2
        } else {
            return nil
        }
    }

    mutating func takeLeft() { total += 1 }
    mutating func takeRight() { total += 2 }
    func finish() {}
}
