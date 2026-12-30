import Foundation

/// 纯 Swift 的最小 ZIP 读取器（store / deflate）。
/// 不依赖 zlib、Compression 或任何第三方库，因此在 Linux（swift test）与 iOS 上行为一致。
public enum ZipReaderError: Error, LocalizedError, Equatable {
    case notZip
    case truncated
    case unsupportedMethod(Int)
    case encrypted
    case inflateFailed

    public var errorDescription: String? {
        switch self {
        case .notZip: return "不是有效的 ZIP 归档"
        case .truncated: return "ZIP 数据被截断"
        case .unsupportedMethod(let m): return "不支持的 ZIP 压缩方式（method \(m)）"
        case .encrypted: return "不支持加密的 ZIP 条目"
        case .inflateFailed: return "DEFLATE 解压失败（数据损坏）"
        }
    }
}

public struct ZipEntry: Sendable {
    public let path: String
    public let data: Data

    public init(path: String, data: Data) {
        self.path = path
        self.data = data
    }
}

public enum ZipReader {

    /// 读出 ZIP 中所有文件条目（忽略目录条目）。
    public static func read(_ data: Data) throws -> [ZipEntry] {
        let bytes = [UInt8](data)
        let n = bytes.count
        guard n >= 22 else { throw ZipReaderError.notZip }

        // 1. 找 End of Central Directory（从尾部向前扫描）
        var eocd = -1
        let minPos = max(0, n - 65557)
        var i = n - 22
        while i >= minPos {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipReaderError.notZip }

        func le16(_ p: Int) -> Int { Int(bytes[p]) | (Int(bytes[p + 1]) << 8) }
        func le32(_ p: Int) -> Int {
            Int(bytes[p]) | (Int(bytes[p + 1]) << 8) | (Int(bytes[p + 2]) << 16) | (Int(bytes[p + 3]) << 24)
        }

        let total = le16(eocd + 10)
        let cdSize = le32(eocd + 12)
        let cdOffset = le32(eocd + 16)
        guard cdOffset >= 0, cdOffset + cdSize <= n else { throw ZipReaderError.truncated }

        var entries: [ZipEntry] = []
        entries.reserveCapacity(total)
        var p = cdOffset
        var processed = 0
        while processed < total && p + 46 <= cdOffset + cdSize {
            guard le32(p) == 0x02014b50 else { break }
            let flags = le16(p + 8)
            let method = le16(p + 10)
            let compSize = le32(p + 20)
            let uncompSize = le32(p + 24)
            let nameLen = le16(p + 28)
            let extraLen = le16(p + 30)
            let commentLen = le16(p + 32)
            let localOffset = le32(p + 42)
            guard p + 46 + nameLen <= n else { throw ZipReaderError.truncated }
            let nameBytes = Array(bytes[(p + 46)..<(p + 46 + nameLen)])
            let name = String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1)
                ?? ""
            p += 46 + nameLen + extraLen + commentLen
            processed += 1

            if name.hasSuffix("/") { continue }
            if flags & 0x1 != 0 { throw ZipReaderError.encrypted }
            guard localOffset + 30 <= n, le32(localOffset) == 0x04034b50 else { throw ZipReaderError.truncated }
            let lNameLen = le16(localOffset + 26)
            let lExtraLen = le16(localOffset + 28)
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compSize <= n else { throw ZipReaderError.truncated }
            let comp = Array(bytes[dataStart..<dataStart + compSize])

            let out: [UInt8]
            switch method {
            case 0:
                out = comp
            case 8:
                out = try inflate(comp, expectedSize: uncompSize)
            default:
                throw ZipReaderError.unsupportedMethod(method)
            }
            entries.append(ZipEntry(path: name, data: Data(out)))
        }
        return entries
    }

    // MARK: - Raw DEFLATE (RFC 1951)

    private struct BitStream {
        let bytes: [UInt8]
        var pos: Int = 0
        var bitBuf: UInt64 = 0
        var bitCount: Int = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        @inline(__always)
        mutating func need(_ n: Int) -> Int {
            if n == 0 { return 0 }
            fill(n)
            let v = Int(bitBuf & ((UInt64(1) << UInt64(n)) - 1))
            bitBuf >>= UInt64(n)
            bitCount -= n
            return v
        }

        /// 至少垫够 n 位（不消费），读超出输入时补 0 位（由调用方按非法码处理）。
        @inline(__always)
        mutating func fill(_ n: Int) {
            while bitCount < n {
                if pos < bytes.count {
                    bitBuf |= UInt64(bytes[pos]) << UInt64(bitCount)
                    pos += 1
                }
                bitCount += 8
            }
        }

        @inline(__always)
        mutating func drop(_ n: Int) {
            bitBuf >>= UInt64(n)
            bitCount -= n
        }

        mutating func alignToByte() {
            bitBuf = 0
            bitCount = 0
        }
    }

    /// 15 位查表式 Huffman 解码器（O(1)/符号）。
    private struct Huffman {
        static let maxBits = 15
        var table: [UInt32]   // 低 5 位 = 码长，高 27 位 = 符号

        init(lengths: [Int]) {
            let size = 1 << Huffman.maxBits
            var t = [UInt32](repeating: 0, count: size)
            var blCount = [Int](repeating: 0, count: 16)
            for l in lengths where l > 0 && l <= Huffman.maxBits { blCount[l] += 1 }
            var nextCode = [Int](repeating: 0, count: 16)
            var code = 0
            for bits in 1...Huffman.maxBits {
                code = (code + blCount[bits - 1]) << 1
                nextCode[bits] = code
            }
            for (sym, l) in lengths.enumerated() where l > 0 && l <= Huffman.maxBits {
                let c = nextCode[l]
                nextCode[l] += 1
                // 位反转（DEFLATE 的 Huffman 码按 MSB 先行写入，而比特流是 LSB 先行）
                var rev = 0
                var x = c
                var k = 0
                while k < l { rev = (rev << 1) | (x & 1); x >>= 1; k += 1 }
                let entry = (UInt32(sym) << 5) | UInt32(l)
                var idx = rev
                let step = 1 << l
                while idx < size { t[idx] = entry; idx += step }
            }
            table = t
        }

        /// 返回符号；非法码返回 -1。
        @inline(__always)
        func decode(_ s: inout BitStream) -> Int {
            s.fill(Huffman.maxBits)
            let e = table[Int(s.bitBuf & UInt64((1 << Huffman.maxBits) - 1))]
            let len = Int(e & 31)
            if len == 0 { return -1 }
            s.drop(len)
            return Int(e >> 5)
        }
    }

    private static let lengthBase: [Int] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
    ]
    private static let lengthExtra: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
    ]
    private static let distBase: [Int] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
        257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
    ]
    private static let distExtra: [Int] = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
        7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
    ]
    private static let codeLengthOrder: [Int] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    /// 解压原始 DEFLATE 流（无 zlib 头）。
    public static func inflate(_ input: [UInt8], expectedSize: Int? = nil) throws -> [UInt8] {
        var s = BitStream(input)
        var out: [UInt8] = []
        out.reserveCapacity(expectedSize ?? max(1024, input.count * 3))

        func decodeBlock(lit: Huffman, dist: Huffman) throws {
            while true {
                let sym = lit.decode(&s)
                if sym < 0 { throw ZipReaderError.inflateFailed }
                if sym < 256 {
                    out.append(UInt8(sym))
                } else if sym == 256 {
                    return
                } else {
                    let li = sym - 257
                    guard li < lengthBase.count else { throw ZipReaderError.inflateFailed }
                    let length = lengthBase[li] + s.need(lengthExtra[li])
                    let ds = dist.decode(&s)
                    guard ds >= 0, ds < distBase.count else { throw ZipReaderError.inflateFailed }
                    let distance = distBase[ds] + s.need(distExtra[ds])
                    guard distance > 0, distance <= out.count else { throw ZipReaderError.inflateFailed }
                    let start = out.count - distance
                    // 逐字节拷贝（同时天然支持重叠拷贝）
                    var k = 0
                    while k < length {
                        out.append(out[start + k])
                        k += 1
                    }
                }
            }
        }

        var isLast = 0
        while isLast == 0 {
            isLast = s.need(1)
            let type = s.need(2)
            switch type {
            case 0:
                s.alignToByte()
                guard s.pos + 4 <= s.bytes.count else { throw ZipReaderError.inflateFailed }
                let len = Int(s.bytes[s.pos]) | (Int(s.bytes[s.pos + 1]) << 8)
                let nlen = Int(s.bytes[s.pos + 2]) | (Int(s.bytes[s.pos + 3]) << 8)
                guard (len ^ 0xFFFF) == nlen else { throw ZipReaderError.inflateFailed }
                s.pos += 4
                guard s.pos + len <= s.bytes.count else { throw ZipReaderError.inflateFailed }
                out.append(contentsOf: s.bytes[s.pos..<(s.pos + len)])
                s.pos += len

            case 1:
                var ll = [Int](repeating: 0, count: 288)
                for i in 0...143 { ll[i] = 8 }
                for i in 144...255 { ll[i] = 9 }
                for i in 256...279 { ll[i] = 7 }
                for i in 280...287 { ll[i] = 8 }
                let lit = Huffman(lengths: ll)
                let dist = Huffman(lengths: [Int](repeating: 5, count: 30))
                try decodeBlock(lit: lit, dist: dist)

            case 2:
                let hlit = s.need(5) + 257
                let hdist = s.need(5) + 1
                let hclen = s.need(4) + 4
                var cl = [Int](repeating: 0, count: 19)
                for i in 0..<hclen { cl[codeLengthOrder[i]] = s.need(3) }
                let clh = Huffman(lengths: cl)
                var lengths: [Int] = []
                lengths.reserveCapacity(hlit + hdist)
                while lengths.count < hlit + hdist {
                    let sym = clh.decode(&s)
                    if sym < 0 { throw ZipReaderError.inflateFailed }
                    if sym < 16 {
                        lengths.append(sym)
                    } else if sym == 16 {
                        guard let prev = lengths.last else { throw ZipReaderError.inflateFailed }
                        let rep = 3 + s.need(2)
                        lengths.append(contentsOf: [Int](repeating: prev, count: rep))
                    } else if sym == 17 {
                        let rep = 3 + s.need(3)
                        lengths.append(contentsOf: [Int](repeating: 0, count: rep))
                    } else {
                        let rep = 11 + s.need(7)
                        lengths.append(contentsOf: [Int](repeating: 0, count: rep))
                    }
                    if lengths.count > hlit + hdist { throw ZipReaderError.inflateFailed }
                }
                let lit = Huffman(lengths: Array(lengths[0..<hlit]))
                let dist = Huffman(lengths: Array(lengths[hlit..<(hlit + hdist)]))
                try decodeBlock(lit: lit, dist: dist)

            default:
                throw ZipReaderError.inflateFailed
            }
        }
        return out
    }

    // MARK: - 写 ZIP（store，无压缩；用于测试与需要时打包）

    /// 生成一个 store 方式的 ZIP（不压缩）。
    public static func makeStoredZip(_ entries: [(path: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        func append16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func append32(_ d: inout Data, _ v: Int) {
            d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
        }
        for e in entries {
            let nameBytes = Array(e.path.utf8)
            let crc = crc32([UInt8](e.data))
            let offset = out.count
            append32(&out, 0x04034b50)
            append16(&out, 20); append16(&out, 0); append16(&out, 0)
            append16(&out, 0); append16(&out, 0)
            append32(&out, crc); append32(&out, e.data.count); append32(&out, e.data.count)
            append16(&out, nameBytes.count); append16(&out, 0)
            out.append(contentsOf: nameBytes)
            out.append(e.data)

            append32(&central, 0x02014b50)
            append16(&central, 20); append16(&central, 20); append16(&central, 0); append16(&central, 0)
            append16(&central, 0); append16(&central, 0)
            append32(&central, crc); append32(&central, e.data.count); append32(&central, e.data.count)
            append16(&central, nameBytes.count); append16(&central, 0); append16(&central, 0)
            append16(&central, 0); append16(&central, 0); append32(&central, 0)
            append32(&central, offset)
            central.append(contentsOf: nameBytes)
        }
        let cdOffset = out.count
        out.append(central)
        append32(&out, 0x06054b50)
        append16(&out, 0); append16(&out, 0)
        append16(&out, entries.count); append16(&out, entries.count)
        append32(&out, central.count); append32(&out, cdOffset)
        append16(&out, 0)
        return out
    }

    static func crc32(_ bytes: [UInt8]) -> Int {
        var crc: UInt32 = 0xFFFFFFFF
        for b in bytes {
            crc ^= UInt32(b)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : (crc >> 1)
            }
        }
        return Int(crc ^ 0xFFFFFFFF)
    }
}
