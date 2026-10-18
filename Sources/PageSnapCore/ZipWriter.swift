import Foundation

/// CRC-32 (IEEE 802.3, ZIP에서 쓰는 다항식).
public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1
        }
        return c
    }

    public static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

/// ZIP 항목 하나.
public struct ZipEntry: Sendable, Equatable {
    public var path: String
    public var data: Data

    public init(path: String, data: Data) {
        self.path = path
        self.data = data
    }

    public init(path: String, text: String) {
        self.path = path
        self.data = Data(text.utf8)
    }
}

/// 압축하지 않고 저장(stored)하는 최소 ZIP 작성기.
/// EPUB은 `mimetype`이 첫 항목이며 압축되지 않아야 하므로 이 방식으로 충분하다.
/// 이미지는 이미 JPEG로 압축되어 있고, 텍스트는 크기가 작다.
public enum ZipWriter {
    public enum ZipError: Error, Equatable {
        case tooLarge
    }

    public static func archive(_ entries: [ZipEntry], date: Date = Date()) throws -> Data {
        let (dosTime, dosDate) = dosDateTime(date)
        var output = Data()
        var central = Data()

        for entry in entries {
            let name = Data(entry.path.utf8)
            guard entry.data.count < Int(UInt32.max), output.count < Int(UInt32.max) else { throw ZipError.tooLarge }
            let crc = CRC32.checksum(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(output.count)
            let flags: UInt16 = entry.path.allSatisfy(\.isASCII) ? 0 : 0x0800 // UTF-8 이름

            // Local file header
            output.appendLE(UInt32(0x0403_4B50))
            output.appendLE(UInt16(20))          // version needed
            output.appendLE(flags)
            output.appendLE(UInt16(0))           // method: stored
            output.appendLE(dosTime)
            output.appendLE(dosDate)
            output.appendLE(crc)
            output.appendLE(size)                // compressed
            output.appendLE(size)                // uncompressed
            output.appendLE(UInt16(name.count))
            output.appendLE(UInt16(0))           // extra length
            output.append(name)
            output.append(entry.data)

            // Central directory header
            central.appendLE(UInt32(0x0201_4B50))
            central.appendLE(UInt16(20))         // version made by
            central.appendLE(UInt16(20))         // version needed
            central.appendLE(flags)
            central.appendLE(UInt16(0))
            central.appendLE(dosTime)
            central.appendLE(dosDate)
            central.appendLE(crc)
            central.appendLE(size)
            central.appendLE(size)
            central.appendLE(UInt16(name.count))
            central.appendLE(UInt16(0))          // extra
            central.appendLE(UInt16(0))          // comment
            central.appendLE(UInt16(0))          // disk
            central.appendLE(UInt16(0))          // internal attrs
            central.appendLE(UInt32(0))          // external attrs
            central.appendLE(offset)
            central.append(name)
        }

        guard output.count + central.count < Int(UInt32.max), entries.count < Int(UInt16.max) else { throw ZipError.tooLarge }
        let centralOffset = UInt32(output.count)
        output.append(central)

        // End of central directory
        output.appendLE(UInt32(0x0605_4B50))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(entries.count))
        output.appendLE(UInt16(entries.count))
        output.appendLE(UInt32(central.count))
        output.appendLE(centralOffset)
        output.appendLE(UInt16(0))
        return output
    }

    static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, c.year ?? 1980))
        let time = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2)
        let day = UInt16((year - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
        return (time, day)
    }
}

extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }

    mutating func appendLE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8(value >> 24))
    }
}
