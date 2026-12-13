// A buffered file refines the contents and cursor of a random-access file.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/braf/BufferedRandomAccessFile.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BufferedRandomAccessFileModel {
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
        @TLAName("BuffSz") @TLADomain(IntRange(2, through: 2)) package let bufferSize: Int
        @TLAName("Symbols") @TLADomain(FormalSet<FormalSet<Byte>>([[.a, .b]])) package let symbols: FormalSet<Byte>
    }

    package struct State {
        package var dirty: Bool = false
        package var length: Int = 0
        @TLAName("curr") package var cursor: Int = 0
        @TLAName("lo") package var bufferStart: Int = 0
        @TLAName("buff") package var buffer: FileArray
        @TLAName("diskPos") package var diskPosition: Int = 0
        @TLAName("file_content") package var file: FileArray = FileArray(elems: [])
        @TLAName("file_pointer") package var pointer: Int = 0
    }

    package enum Action: Hashable, Sendable {
        @TLAName("FlushBuffer") case flush
        @TLAName("Seek") case seek(offset: Int)
        @TLAName("SetLength") case setLength(newLength: Int)
        @TLAName("Read1") case readByte(byte: Byte)
        @TLAName("Write1") case writeByte(byte: Byte)
        @TLAName("Read") case read(data: FileArray)
        @TLAName("WriteAtMost") case write(data: FileArray)
    }
    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "BufferedRandomAccessFile") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .sequences)
            let maxOffset = config.maxOffset
            let bufferSize = config.bufferSize
            let symbols = config.symbols
            let bytes = symbols.inserting(Byte.arbitrary)
            let offsets = IntRange(0, through: maxOffset)
            let arguments = Sequences(of: bytes, lengths: IntRange(1, through: maxOffset)).mapping { elements in
                FileArray.expression(elems: elements)
            }
            let state = State.initially(in: scope,
                buffer: .value(FileArray.expression(elems:
                SequenceMapping(length: bufferSize) { _ in Byte.arbitrary })))
            let inBuffer = state.cursor >= state.bufferStart && state.cursor < state.bufferStart + bufferSize
            let bufferEnd = state.bufferStart + bufferSize
            let flushEnd = If(state.length < bufferEnd, then: state.length, else: bufferEnd)
            let logicalLength = If(state.file.elems.count >= flushEnd, then: state.file.elems.count, else: flushEnd)
            let overlaid = FileArray.expression(elems: SequenceMapping(length: logicalLength) { i in
                If(i > state.bufferStart && i <= flushEnd, then: state.buffer.elems[i - state.bufferStart],
                   else: If(i <= state.file.elems.count, then: state.file.elems[i], else: Byte.arbitrary))
            })
            let logicalFile = If(state.length > state.bufferStart, then: overlaid, else: state.file)
            Do(Action.Label.flush, when: state.dirty) {
                If(state.length > state.bufferStart) {
                    state.file.set(overlaid)
                    state.pointer.set(flushEnd)
                    state.diskPosition.set(state.pointer)
                }
                state.dirty.set(false)
            }
            Do(Action.Label.seek, over: offsets) { offset in
                If(offset < state.bufferStart || offset >= state.bufferStart + bufferSize) {
                    Guard(!state.dirty)
                    state.bufferStart.set(offset.integerDivided(by: bufferSize) * bufferSize)
                    state.buffer.set(FileArray.expression(elems: SequenceMapping(length: bufferSize) { i in
                        If(state.bufferStart + i <= state.file.elems.count, then: state.file.elems[state.bufferStart + i], else: Byte.arbitrary)
                    }))
                    state.pointer.set(If(state.bufferStart + bufferSize < state.file.elems.count, then: state.bufferStart + bufferSize, else: state.file.elems.count))
                    state.diskPosition.set(state.pointer)
                }
                state.cursor.set(offset)
            }
            Do(Action.Label.setLength, over: offsets) { newLength in
                With(offsets) { nextPointer in
                    Guard(state.file.elems.count <= newLength || state.pointer <= newLength || nextPointer == newLength)
                    state.file.set(FileArray.expression(elems: SequenceMapping(length: newLength) { i in
                        If(i <= state.file.elems.count, then: state.file.elems[i], else: Byte.arbitrary)
                    }))
                    state.pointer.set(nextPointer)
                    state.diskPosition.set(nextPointer)
                    state.length.set(newLength)
                    state.cursor.set(If(state.cursor > newLength, then: newLength, else: state.cursor))
                    state.buffer.set(FileArray.expression(elems: SequenceMapping(length: bufferSize) { i in
                        If(state.bufferStart + i <= newLength, then: state.buffer.elems[i], else: Byte.arbitrary)
                    }))
                }
            }
            Do(Action.Label.readByte, over: bytes) { byte in
                Guard(inBuffer && state.cursor < state.length)
                Guard(byte == state.buffer.elems[state.cursor - state.bufferStart + 1])
                state.cursor += 1
            }
            Do(Action.Label.writeByte, over: bytes) { byte in
                Guard(inBuffer && state.cursor + 1 <= maxOffset)
                state.buffer.set(FileArray.expression(elems: SequenceMapping(length: bufferSize) { i in
                    If(i == state.cursor - state.bufferStart + 1, then: byte, else: state.buffer.elems[i])
                }))
                state.cursor += 1
                state.dirty.set(true)
                state.length.set(If(state.length > state.cursor, then: state.length, else: state.cursor))
            }
            Do(Action.Label.read, over: arguments) { data in
                Guard(inBuffer)
                Guard(data.elems.count <= state.length - state.cursor && data.elems.count <= state.bufferStart + bufferSize - state.cursor)
                Guard(IntRange(1, through: data.elems.count).allSatisfy { i in data.elems[i] == state.buffer.elems[state.cursor - state.bufferStart + i] })
                state.cursor += data.elems.count
            }
            Do(Action.Label.write, over: arguments) { data in
                Guard(inBuffer)
                let room = state.bufferStart + bufferSize - state.cursor
                let written = If(room < data.elems.count, then: room, else: data.elems.count)
                Guard(state.cursor + written <= maxOffset)
                state.buffer.set(FileArray.expression(elems: SequenceMapping(length: bufferSize) { i in
                    If(i > state.cursor - state.bufferStart && i <= state.cursor - state.bufferStart + written,
                       then: data.elems[i - (state.cursor - state.bufferStart)], else: state.buffer.elems[i])
                }))
                state.dirty.set(true)
                state.cursor += written
                state.length.set(If(state.length > state.cursor, then: state.length, else: state.cursor))
            }
            Invariant("TypeOK") {
                Bool.all.contains(state.dirty) && offsets.contains(state.length) && offsets.contains(state.cursor) && offsets.contains(state.bufferStart)
                    && offsets.contains(state.diskPosition) && offsets.contains(state.pointer) && state.buffer.elems.count == bufferSize
                    && state.file.elems.count <= maxOffset && Sequences(of: bytes).contains(state.file.elems)
                    && Sequences(of: bytes).contains(state.buffer.elems)
            }
            Invariant("Inv1") { state.length == logicalFile.elems.count && state.diskPosition == state.pointer }
            let bufferedOffsets = IntRange(state.bufferStart, through: flushEnd - 1)
            Invariant("Inv3") { bufferedOffsets.allSatisfy { i in logicalFile.elems[i + 1] == state.buffer.elems[i - state.bufferStart + 1] } }
            Invariant("Inv4") { IntRange(0, through: state.length - 1).allSatisfy { i in
                bufferedOffsets.contains(i) || logicalFile.elems[i + 1] == If(i < state.file.elems.count, then: state.file.elems[i + 1], else: Byte.arbitrary)
            } }
            Invariant("Inv5") { state.dirty || bufferedOffsets.allSatisfy { i in
                state.buffer.elems[i - state.bufferStart + 1] == If(i < state.file.elems.count, then: state.file.elems[i + 1], else: Byte.arbitrary)
            } }
            let abstraction = Instance(of: RandomAccessFileModel.Machine.self) {
                Bind(\.maxOffset, projecting: maxOffset)
                Bind(\.symbols, projecting: symbols)
            }
            Refinement("Safety", instance: abstraction, behavior: .initialAndNext) {
                Map(\.content, projecting: logicalFile)
                Map(\.pointer, from: state.cursor)
            }
            let symbolSymmetry = Symmetry(symbols)
            symbolSymmetry
        }
    }
}

package enum BufferedRandomAccessFileChecks {
    package typealias Run = BufferedRandomAccessFileModel.Machine.ValidationScenario

    package static var bufferedFile: Run {
        get throws {
            try .run("BufferedFile",
                configuration: .init(maxOffset: 3, bufferSize: 2, symbols: [.a, .b]),
                checking: [.TypeOK, .Inv1, .Inv3, .Inv4, .Inv5, .Safety], symmetry: .symbolSymmetry)
        }
    }
}
