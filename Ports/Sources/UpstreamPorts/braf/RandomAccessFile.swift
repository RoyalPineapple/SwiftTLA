// The abstract file used by BufferedRandomAccessFile's refinement. Offsets start at zero.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/braf/BufferedRandomAccessFile.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum RandomAccessFileModel {
    package enum Byte: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a = "A", b = "B", arbitrary = "ArbitrarySymbol"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .arbitrary }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct FileArray: Hashable, Sendable, FormalCollectionElement {
        package let elems: [Byte]
    }
    package struct Configuration {
        @TLAName("MaxOffset") @TLADomain(IntRange(3, through: 3)) package let maxOffset: Int
        @TLAName("Symbols") @TLADomain(FormalSet<FormalSet<Byte>>([[.a, .b]])) package let symbols: FormalSet<Byte>
    }

    package struct State {
        @TLAName("file_content") package var content: FileArray = FileArray(elems: [])
        @TLAName("file_pointer") package var pointer: Int = 0
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Seek") case seek(offset: Int)
        @TLAName("SetLength") case setLength(length: Int)
        @TLAName("Read") case read(data: FileArray)
        @TLAName("Write") case write(data: FileArray)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "RandomAccessFile") { (state: State.Fields, config: Configuration.Fields) in
            Extends(.naturals, .sequences)
            let maxOffset = config.maxOffset
            let symbols = config.symbols
            let bytes = symbols.inserting(Byte.arbitrary)
            let offsets = IntRange(0, through: maxOffset)
            let arguments = Sequences(of: bytes, lengths: IntRange(1, through: maxOffset)).mapping { elements in
                FileArray.expression(elems: elements)
            }

            Do(Action.Label.seek, over: offsets) { offset in
                state.pointer.set(offset)
            }
            Do(Action.Label.setLength, over: offsets) { length in
                // Truncating past the cursor fixes it at EOF. The published spec permits any offset otherwise.
                With(offsets) { nextPointer in
                    Guard(state.content.elems.count <= length || state.pointer <= length || nextPointer == length)
                    state.content.set(FileArray.expression(elems: SequenceMapping(length: length) { i in
                        If(i <= state.content.elems.count, then: state.content.elems[i], else: Byte.arbitrary)
                    }))
                    state.pointer.set(nextPointer)
                }
            }
            Do(Action.Label.read, over: arguments) { data in
                Guard(state.pointer + data.elems.count <= state.content.elems.count)
                Guard(IntRange(1, through: data.elems.count).allSatisfy { i in
                    data.elems[i] == state.content.elems[state.pointer + i]
                })
                state.pointer.set(state.pointer + data.elems.count)
            }
            Do(Action.Label.write, over: arguments) { data in
                Guard(state.pointer + data.elems.count <= maxOffset)
                let end = state.pointer + data.elems.count
                let length = If(state.content.elems.count >= end, then: state.content.elems.count, else: end)
                state.content.set(FileArray.expression(elems: SequenceMapping(length: length) { i in
                    If(i > state.pointer && i <= end, then: data.elems[i - state.pointer],
                       else: If(i <= state.content.elems.count, then: state.content.elems[i], else: Byte.arbitrary))
                }))
                state.pointer.set(state.pointer + data.elems.count)
            }
            Invariant("TypeOK") {
                Sequences(of: bytes).contains(state.content.elems) && state.content.elems.count <= maxOffset && offsets.contains(state.pointer)
            }
        }
    }
}

package enum RandomAccessFileChecks {
    package static var fileContract: RandomAccessFileModel.Machine.ValidationScenario {
        get throws {
            try .run("FileContract",
                configuration: .init(maxOffset: 3, symbols: [.a, .b]), checking: [.TypeOK])
        }
    }
}
