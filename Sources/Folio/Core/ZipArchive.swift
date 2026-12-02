import Foundation
import zlib

/// Minimal, standards-compliant pure-Swift ZIP writer backed by macOS system `libz`.
/// Supports uncompressed (`STORED`) entries (required for ODF `mimetype`) and raw `DEFLATE`.
public struct ZipArchive {
    public struct Entry {
        public let path: String
        public let data: Data
        public let compress: Bool

        public init(path: String, data: Data, compress: Bool = true) {
            self.path = path
            self.data = data
            self.compress = compress
        }
    }

    private var entries: [Entry] = []

    public init() {}

    public mutating func add(path: String, data: Data, compress: Bool = true) {
        entries.append(Entry(path: path, data: data, compress: compress))
    }

    public mutating func add(path: String, text: String, compress: Bool = true) {
        add(path: path, data: Data(text.utf8), compress: compress)
    }

    public func build(timestamp: Date = Date()) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        let (dosTime, dosDate) = Self.dosDateTime(from: timestamp)

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let isPureASCII = entry.path.utf8.allSatisfy { $0 < 0x80 }
            let flags: UInt16 = isPureASCII ? 0x0000 : 0x0800 // Bit 11 = UTF-8 filename

            let uncompressed = entry.data
            let crc = Self.crc32Value(for: uncompressed)

            let method: UInt16
            let payload: Data
            if entry.compress, !uncompressed.isEmpty,
               let deflated = Self.rawDeflate(uncompressed),
               deflated.count < uncompressed.count {
                method = 8 // DEFLATE
                payload = deflated
            } else {
                method = 0 // STORED
                payload = uncompressed
            }

            let localHeaderOffset = UInt32(archive.count)

            // Local file header (30 bytes + filename)
            archive.appendLE(UInt32(0x04034b50)) // Signature
            archive.appendLE(UInt16(20))         // Version needed (2.0)
            archive.appendLE(flags)              // General purpose bit flag
            archive.appendLE(method)             // Compression method
            archive.appendLE(dosTime)            // Last mod file time
            archive.appendLE(dosDate)            // Last mod file date
            archive.appendLE(crc)                // CRC-32
            archive.appendLE(UInt32(payload.count))
            archive.appendLE(UInt32(uncompressed.count))
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0))          // Extra field length
            archive.append(nameData)
            archive.append(payload)

            // Central directory file header (46 bytes + filename)
            centralDirectory.appendLE(UInt32(0x02014b50)) // Signature
            centralDirectory.appendLE(UInt16(20))         // Version made by
            centralDirectory.appendLE(UInt16(20))         // Version needed
            centralDirectory.appendLE(flags)              // General purpose bit flag
            centralDirectory.appendLE(method)             // Compression method
            centralDirectory.appendLE(dosTime)            // Last mod file time
            centralDirectory.appendLE(dosDate)            // Last mod file date
            centralDirectory.appendLE(crc)                // CRC-32
            centralDirectory.appendLE(UInt32(payload.count))
            centralDirectory.appendLE(UInt32(uncompressed.count))
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0))          // Extra field length
            centralDirectory.appendLE(UInt16(0))          // File comment length
            centralDirectory.appendLE(UInt16(0))          // Disk number start
            centralDirectory.appendLE(UInt16(0))          // Internal file attributes
            centralDirectory.appendLE(UInt32(0))          // External file attributes
            centralDirectory.appendLE(localHeaderOffset)  // Relative offset of local header
            centralDirectory.append(nameData)
        }

        let centralDirectoryOffset = UInt32(archive.count)
        let centralDirectorySize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory record (22 bytes)
        archive.appendLE(UInt32(0x06054b50)) // Signature
        archive.appendLE(UInt16(0))          // Number of this disk
        archive.appendLE(UInt16(0))          // Disk where central directory starts
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(centralDirectorySize)
        archive.appendLE(centralDirectoryOffset)
        archive.appendLE(UInt16(0))          // ZIP file comment length

        return archive
    }

    // MARK: - zlib helpers

    private static func crc32Value(for data: Data) -> UInt32 {
        guard !data.isEmpty else { return 0 }
        return data.withUnsafeBytes { rawBuffer in
            guard let ptr = rawBuffer.bindMemory(to: Bytef.self).baseAddress else { return 0 }
            return UInt32(zlib.crc32(0, ptr, uInt(data.count)))
        }
    }

    private static func rawDeflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }

        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS, // Negative windowBits => raw DEFLATE (no zlib header/trailer)
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        let chunkSize = 16_384
        var output = Data(capacity: max(256, data.count / 2))
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let success: Bool = data.withUnsafeBytes { rawInput in
            guard let inputPtr = rawInput.bindMemory(to: Bytef.self).baseAddress else { return false }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inputPtr)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            repeat {
                let produced: Int = buffer.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    status = deflate(&stream, Z_FINISH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
            } while status == Z_OK

            return status == Z_STREAM_END
        }

        return success ? output : nil
    }

    private static func dosDateTime(from date: Date) -> (UInt16, UInt16) {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, comps.year ?? 2026))
        let month = max(1, min(12, comps.month ?? 1))
        let day = max(1, min(31, comps.day ?? 1))
        let hour = max(0, min(23, comps.hour ?? 0))
        let minute = max(0, min(59, comps.minute ?? 0))
        let second = max(0, min(59, comps.second ?? 0))

        let dosTime = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
