// A buffered file refines the contents and cursor of a random-access file.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/braf/BufferedRandomAccessFile.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "BufferedRandomAccessFile")
package struct BufferedRandomAccessFileModel {
    package enum Byte: CaseIterable {
        @TLAName("A") case a
        @TLAName("B") case b
        @TLAName("ArbitrarySymbol") case arbitrary
        package static var defaultValue: Self { .arbitrary }
    }
    package struct FileArray: Hashable, Sendable {
        package let elems: [Byte]
    }
    @TLAName("MaxOffset") package let maxOffset: Int
    @TLAName("BuffSz") package let bufferSize: Int
    @TLAName("Symbols") @TLADomain(Set<Set<Byte>>([[.a, .b]])) package let symbols: Set<Byte>

    private(set) package var dirty = false
    private(set) package var length = 0
    @TLAName("curr") private(set) package var cursor = 0
    @TLAName("lo") private(set) package var bufferStart = 0
    @TLAName("buff") private(set) package var buffer: FileArray
    @TLAName("diskPos") private(set) package var diskPosition = 0
    @TLAName("file_content") private(set) package var file: FileArray = FileArray(elems: [])
    @TLAName("file_pointer") private(set) package var pointer = 0

    init(maxOffset: Int, bufferSize: Int, symbols: Set<Byte>) {
        self.maxOffset = maxOffset
        self.bufferSize = bufferSize
        self.symbols = symbols
        buffer = FileArray(elems: (0..<bufferSize).map { _ in Byte.arbitrary })
    }

    @Assumption var validBounds: Bool { maxOffset >= 0 && bufferSize > 0 }
    @Symmetry var symbolSymmetry: Set<Byte> { symbols }

    var bytes: Set<Byte> { symbols.union([Byte.arbitrary]) }
    var offsets: ClosedRange<Int> { 0...maxOffset }
    var arguments: Set<FileArray> { Set(Array.all(of: bytes, counts: 1...maxOffset).map { FileArray(elems: $0) }) }

    var inBuffer: Bool { cursor >= bufferStart && cursor < bufferStart + bufferSize }
    var bufferEnd: Int { bufferStart + bufferSize }
    var flushEnd: Int { length < bufferEnd ? length : bufferEnd }
    var logicalLength: Int { file.elems.count >= flushEnd ? file.elems.count : flushEnd }
    var overlaid: FileArray {
        FileArray(elems: (0..<logicalLength).map { index in
            index >= bufferStart && index < flushEnd ? buffer.elems[index - bufferStart]
                : index < file.elems.count ? file.elems[index] : Byte.arbitrary
        })
    }
    var logicalFile: FileArray { length > bufferStart ? overlaid : file }
    var bufferedOffsets: Range<Int> { bufferStart..<(flushEnd >= bufferStart ? flushEnd : bufferStart) }

    @TLAName("FlushBuffer") @Action mutating func flush() throws {
        try require(dirty)
        if length > bufferStart {
            file = overlaid
            pointer = flushEnd
            diskPosition = pointer
        }
        dirty = false
    }

    @TLAName("Seek") @Action mutating func seek(@In(\Self.offsets) offset: Int) throws {
        if offset < bufferStart || offset >= bufferEnd {
            try require(!dirty)
            bufferStart = (offset / bufferSize) * bufferSize
            buffer = FileArray(elems: (0..<bufferSize).map { index in
                bufferStart + index < file.elems.count ? file.elems[bufferStart + index] : Byte.arbitrary
            })
            pointer = bufferEnd < file.elems.count ? bufferEnd : file.elems.count
            diskPosition = pointer
        }
        cursor = offset
    }

    @TLAName("SetLength") @Action mutating func setLength(@In(\Self.offsets) newLength: Int) throws {
        let nextPointer = try oneOf(offsets)
        try require(file.elems.count <= newLength || pointer <= newLength || nextPointer == newLength)
        file = FileArray(elems: (0..<newLength).map { index in
            index < file.elems.count ? file.elems[index] : Byte.arbitrary
        })
        pointer = nextPointer
        diskPosition = nextPointer
        length = newLength
        cursor = cursor > newLength ? newLength : cursor
        buffer = FileArray(elems: (0..<bufferSize).map { index in
            bufferStart + index < newLength ? file.elems[bufferStart + index] : Byte.arbitrary
        })
    }

    @TLAName("Read1") @Action mutating func readByte(@In(\Self.bytes) byte: Byte) throws {
        try require(inBuffer && cursor < length)
        try require(byte == buffer.elems[cursor - bufferStart])
        cursor += 1
    }

    @TLAName("Write1") @Action mutating func writeByte(@In(\Self.bytes) byte: Byte) throws {
        try require(inBuffer && cursor + 1 <= maxOffset)
        buffer = FileArray(elems: (0..<bufferSize).map { index in
            index == cursor - bufferStart ? byte : buffer.elems[index]
        })
        cursor += 1
        dirty = true
        length = length > cursor ? length : cursor
    }

    @TLAName("Read") @Action mutating func read(@In(\Self.arguments) data: FileArray) throws {
        try require(inBuffer)
        try require(data.elems.count <= length - cursor && data.elems.count <= bufferEnd - cursor)
        try require((0..<data.elems.count).allSatisfy { index in
            data.elems[index] == buffer.elems[cursor - bufferStart + index]
        })
        cursor += data.elems.count
    }

    @TLAName("WriteAtMost") @Action mutating func write(@In(\Self.arguments) data: FileArray) throws {
        try require(inBuffer)
        let room = bufferEnd - cursor
        let written = room < data.elems.count ? room : data.elems.count
        try require(cursor + written <= maxOffset)
        buffer = FileArray(elems: (0..<bufferSize).map { index in
            index >= cursor - bufferStart && index < cursor - bufferStart + written
                ? data.elems[index - (cursor - bufferStart)] : buffer.elems[index]
        })
        dirty = true
        cursor += written
        length = length > cursor ? length : cursor
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        offsets.contains(length) && offsets.contains(cursor) && offsets.contains(bufferStart)
            && offsets.contains(diskPosition) && offsets.contains(pointer) && buffer.elems.count == bufferSize
            && file.elems.count <= maxOffset && Array.all(of: bytes).contains(file.elems) && Array.all(of: bytes).contains(buffer.elems)
    }
    @TLAName("Inv1") @Invariant var matchingOffsets: Bool { length == logicalFile.elems.count && diskPosition == pointer }
    @TLAName("Inv3") @Invariant var bufferedPrefix: Bool {
        bufferedOffsets.allSatisfy { index in logicalFile.elems[index] == buffer.elems[index - bufferStart] }
    }
    @TLAName("Inv4") @Invariant var unbufferedBytes: Bool {
        (0..<length).allSatisfy { index in
            bufferedOffsets.contains(index) || logicalFile.elems[index] == (index < file.elems.count ? file.elems[index] : Byte.arbitrary)
        }
    }
    @TLAName("Inv5") @Invariant var cleanBuffer: Bool {
        dirty || bufferedOffsets.allSatisfy { index in
            buffer.elems[index - bufferStart] == (index < file.elems.count ? file.elems[index] : Byte.arbitrary)
        }
    }

    @TLAName("Safety") @Refinement(behavior: .initialAndNext)
    var randomAccess: (configuration: RandomAccessFileModel.Configuration, state: RandomAccessFileModel.State) {
        get throws {
            (configuration: try .init(maxOffset: maxOffset, symbols: SwiftTLA.formalProjection(symbols)),
             state: .init(content: SwiftTLA.formalProjection(logicalFile), pointer: cursor))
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
