import Foundation

/// A picture as linear floats, four a pixel, its top row first.
struct Picture {
    let width: Int
    let height: Int
    var values: [Float]

    init(width: Int, height: Int, values: [Float]) {
        self.width = width
        self.height = height
        self.values = values
    }

    /// Its size, then the bytes of its half floats, all the low ones before
    /// all the high ones so that they pack well; packed, if a Mac wrote it.
    init(contentsOf url: URL) throws {
        var data = try Data(contentsOf: url)
        #if canImport(Darwin)
        data = (try? (data as NSData).decompressed(using: .lzfse) as Data) ?? data
        #endif
        let bytes = [UInt8](data)
        width = Int(bytes[0]) | Int(bytes[1]) << 8
        height = Int(bytes[2]) | Int(bytes[3]) << 8
        let count = width * height * 4
        values = (0..<count).map { Float(Float16(bitPattern: UInt16(bytes[4 + $0]) | UInt16(bytes[4 + count + $0]) << 8)) }
    }

    func write(to url: URL) throws {
        let half = values.map { Float16($0).bitPattern }
        var bytes = [UInt8(width & 255), UInt8(width >> 8), UInt8(height & 255), UInt8(height >> 8)]
        bytes += half.map { UInt8($0 & 255) }
        bytes += half.map { UInt8($0 >> 8) }
        var data = Data(bytes)
        #if canImport(Darwin)
        data = try (data as NSData).compressed(using: .lzfse) as Data
        #endif
        try data.write(to: url)
    }

    subscript(x: Int, y: Int) -> SIMD4<Float> {
        let i = (y * width + x) * 4
        return SIMD4(values[i], values[i + 1], values[i + 2], values[i + 3])
    }
}
