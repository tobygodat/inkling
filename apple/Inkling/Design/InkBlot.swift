#if os(iOS)
import QuartzCore

/// The hole a new paper soaks through the old one: clear where the ink has reached, black where the
/// page is still dry, with a front the grain of the paper pulls ahead here and holds back there.
/// Two stills of one soak, so a crossfade between them as they grow carries the front along.
nonisolated struct InkBlot: Sendable {
    /// Just landed, nearly round, and spread, with its fingers out.
    static let landed = InkBlot(pull: 0.15, feather: 0.08)
    static let spread = InkBlot(pull: 0.42, feather: 0.15)

    /// Half the image's width, where the front's mean radius is 1.
    static let half = 1.7

    let image: CGImage
    /// How far out the ink has left nothing dry, in each of a turn's 64 directions.
    private let clear: [Double]

    private init(pull: Double, feather: Double) {
        let side = 256
        var pixels = [UInt32](repeating: 0, count: side * side)
        var clear = [Double](repeating: Self.half, count: 64)
        for row in 0..<side {
            for column in 0..<side {
                let x = (Double(column) + 0.5) / Double(side) * 2 * Self.half - Self.half
                let y = (Double(row) + 0.5) / Double(side) * 2 * Self.half - Self.half
                let radius = (x * x + y * y).squareRoot()
                let grain = Self.grain(x * 2.2 + 20, y * 2.2 + 20, seed: 3) + 0.35 * Self.grain(x * 7 + 20, y * 7 + 20, seed: 4)
                let front = radius - grain * pull * min(1, radius * 1.4)
                let dry = min(1, max(0, (front - 1 + feather) / (2 * feather)))
                let alpha = dry * dry * (3 - 2 * dry)
                pixels[row * side + column] = UInt32(alpha * 255) << 24
                if alpha > 0.02 {
                    let way = Self.way(x, y)
                    clear[way] = min(clear[way], radius)
                }
            }
        }
        // Black under an alpha, in Core Animation's own layout, so nothing converts it at the tap.
        let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: layout,
                        provider: CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData)!,
                        decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        self.clear = clear
    }

    /// The mean radius at which the ink from `origin` has covered every edge of a page.
    func reach(from origin: CGPoint, over size: CGSize) -> CGFloat {
        let edges = stride(from: 0.0, through: 1, by: 0.125).flatMap { part in
            [CGPoint(x: size.width * part, y: 0), CGPoint(x: size.width * part, y: size.height),
             CGPoint(x: 0, y: size.height * part), CGPoint(x: size.width, y: size.height * part)]
        }
        return edges.map { point in
            let x = point.x - origin.x, y = point.y - origin.y
            let way = Self.way(x, y)
            // The next directions over as well, for an edge that runs between two samples.
            let least = [way, (way + 1) % 64, (way + 63) % 64].map { clear[$0] }.min()!
            return hypot(x, y) / least
        }.max()!
    }

    private static func way(_ x: Double, _ y: Double) -> Int {
        Int((atan2(y, x) / (2 * .pi) + 1) * 64) % 64
    }

    /// Three octaves of smooth noise, from -1 to 1.
    private static func grain(_ x: Double, _ y: Double, seed: UInt32) -> Double {
        let sum = 0.55 * noise(x, y, seed) + 0.3 * noise(x * 2.1 + 7, y * 2.1 + 3, seed) + 0.15 * noise(x * 4.3 + 1, y * 4.3 + 9, seed)
        return sum * 2 - 1
    }

    private static func noise(_ x: Double, _ y: Double, _ seed: UInt32) -> Double {
        func corner(_ column: Double, _ row: Double) -> Double {
            var hash = UInt32(column) &* 374_761_393 &+ UInt32(row) &* 668_265_263 &+ seed &* 2_246_822_519
            hash = (hash ^ (hash >> 13)) &* 1_274_126_177
            return Double(hash ^ (hash >> 16)) / Double(UInt32.max)
        }
        let left = x.rounded(.down), top = y.rounded(.down)
        let across = x - left, down = y - top
        let u = across * across * (3 - 2 * across), v = down * down * (3 - 2 * down)
        return (corner(left, top) * (1 - u) + corner(left + 1, top) * u) * (1 - v)
            + (corner(left, top + 1) * (1 - u) + corner(left + 1, top + 1) * u) * v
    }
}

/// Masks the page in its old paper and soaks it away, all on the render server.
final class InkMask {
    let layer = CALayer()
    /// The ink a drop makes as it lands.
    private static let drop: CGFloat = 60

    /// Lays the dry page over `size`, wet only under a drop at `origin`.
    func place(at origin: CGPoint, in size: CGSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let reach = InkBlot.spread.reach(from: origin, over: size)
        let side = reach * InkBlot.half * 2
        layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        layer.position = origin
        layer.contents = InkBlot.landed.image
        layer.transform = CATransform3DMakeScale(Self.drop / reach, Self.drop / reach, 1)
        // Dry page on every side of the blot, to the page's far edges while the blot is a drop.
        let far = max(size.width, size.height) * reach / Self.drop, seam = side * 0.02
        layer.sublayers = [
            CGRect(x: -far, y: -far, width: far + seam, height: side + far * 2),
            CGRect(x: side - seam, y: -far, width: far + seam, height: side + far * 2),
            CGRect(x: 0, y: -far, width: side, height: far + seam),
            CGRect(x: 0, y: side - seam, width: side, height: far + seam),
        ].map { frame in
            let dry = CALayer()
            dry.frame = frame
            dry.backgroundColor = CGColor(gray: 0, alpha: 1)
            return dry
        }
        CATransaction.commit()
    }

    func soak() {
        let grow = CABasicAnimation(keyPath: "transform")
        grow.toValue = CATransform3DIdentity
        let finger = CABasicAnimation(keyPath: "contents")
        finger.toValue = InkBlot.spread.image
        let soak = CAAnimationGroup()
        soak.animations = [grow, finger]
        soak.duration = InklingMotion.paperDuration
        soak.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.1, 0.7, 0.6)
        soak.fillMode = .forwards
        soak.isRemovedOnCompletion = false
        layer.add(soak, forKey: "soak")
    }
}
#endif
