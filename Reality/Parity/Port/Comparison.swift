import Foundation

/// How far the port's picture is from Apple's.
struct Comparison {
    /// Pixels off by more than the scene allows, away from edges, in a
    /// hundred.
    var outliers: Float = 0
    /// The error half of the pixels are under, and 99 in a hundred, as a
    /// share of Apple's value.
    var median: Float = 0
    var most: Float = 0
    /// Where the worst pixel is, and both values there.
    var worst: (x: Int, y: Int, apple: SIMD4<Float>, port: SIMD4<Float>) = (0, 0, SIMD4(), SIMD4())

    /// A difference this small never counts: it is under what a dark pixel
    /// shows.
    static let floor: Float = 0.004

    init(apple: Picture, port: Picture, tolerance: Float) {
        guard apple.width == port.width, apple.height == port.height else {
            outliers = 100
            return
        }
        var errors: [Float] = []
        var bad = 0, worstError: Float = 0
        for y in 0..<apple.height {
            for x in 0..<apple.width {
                let a = apple[x, y], p = port[x, y]
                var error: Float = 0
                for channel in 0..<4 { error = max(error, abs(a[channel] - p[channel]) / max(abs(a[channel]), Self.floor / tolerance)) }
                errors.append(error)
                guard error > tolerance else { continue }
                // At an edge a pixel may take any value near it has.
                var low = a, high = a
                for near in [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)] {
                    let nx = x + near.0, ny = y + near.1
                    guard nx >= 0, ny >= 0, nx < apple.width, ny < apple.height else { continue }
                    low = pointwiseMin(low, apple[nx, ny])
                    high = pointwiseMax(high, apple[nx, ny])
                }
                var isOff = false
                for channel in 0..<4 {
                    let slack = max(abs(a[channel]) * tolerance, Self.floor)
                    if p[channel] < low[channel] - slack || p[channel] > high[channel] + slack { isOff = true }
                }
                guard isOff else { continue }
                bad += 1
                if error > worstError {
                    worstError = error
                    worst = (x, y, a, p)
                }
            }
        }
        errors.sort()
        outliers = Float(bad) / Float(errors.count) * 100
        median = errors[errors.count / 2]
        most = errors[errors.count * 99 / 100]
    }
}
