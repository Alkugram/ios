import Foundation

/// The ticks per second of an MP4 file's video track, the unit of a video message's display events. Read from the box
/// headers alone, so a file of any size costs a few small reads. `readBytes` gets an offset and a count.
public func roundVideoTimescale(size: UInt64, readBytes: (UInt64, Int) -> [UInt8]?) -> Int32? {
    func read(_ offset: UInt64, _ count: Int) -> [UInt8]? {
        guard offset + UInt64(count) <= size, let bytes = readBytes(offset, count), bytes.count == count else {
            return nil
        }
        return bytes
    }
    func number(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        return bytes.reduce(0, { $0 << 8 | UInt64($1) })
    }
    /// The payload ranges of the boxes named `name` directly inside `range`.
    func boxes(_ name: String, in range: Range<UInt64>) -> [Range<UInt64>] {
        var result: [Range<UInt64>] = []
        var offset = range.lowerBound
        var count = 0
        while offset + 8 <= range.upperBound && count < 10000, let header = read(offset, 8) {
            count += 1
            var headerSize: UInt64 = 8
            var boxSize = number(header[0 ..< 4])
            if boxSize == 1 {
                guard let largeSize = read(offset + 8, 8) else {
                    break
                }
                boxSize = number(largeSize[0 ..< 8])
                headerSize = 16
            } else if boxSize == 0 {
                boxSize = range.upperBound - offset
            }
            if boxSize < headerSize || boxSize > range.upperBound - offset {
                break
            }
            if header[4 ..< 8].elementsEqual(name.utf8) {
                result.append(offset + headerSize ..< offset + boxSize)
            }
            offset += boxSize
        }
        return result
    }

    for movie in boxes("moov", in: 0 ..< size) {
        for track in boxes("trak", in: movie) {
            for media in boxes("mdia", in: track) {
                guard let handler = boxes("hdlr", in: media).first, let handlerType = read(handler.lowerBound + 8, 4), handlerType.elementsEqual("vide".utf8) else {
                    continue
                }
                guard let header = boxes("mdhd", in: media).first, let version = read(header.lowerBound, 1)?.first else {
                    continue
                }
                guard let value = read(header.lowerBound + (version == 1 ? 20 : 12), 4) else {
                    continue
                }
                let timescale = number(value[0 ..< 4])
                if timescale > 0 && timescale <= UInt64(Int32.max) {
                    return Int32(timescale)
                }
            }
        }
    }
    return nil
}
