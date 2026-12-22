@_silgen_name("ink_blot")
func masks(_ spread: UInt8, _ pixels: UnsafeMutablePointer<UInt8>, _ count: Int,
           _ points: UnsafePointer<Double>, _ n: Int, _ distances: UnsafeMutablePointer<Double>, _ m: Int)
@_silgen_name("ink_range")
func ranges(_ bytes: UnsafePointer<UInt8>, _ size: Int, _ a: Int, _ n: Int, _ len: UnsafeMutablePointer<Int>) -> Int

var mismatches = 0
var seed: UInt64 = 31
func random(_ n: Int) -> Int {
    seed = seed &* 6364136223846793005 &+ 1
    return Int(seed >> 32) % n
}
for (i, blot) in [InkBlot.landed, InkBlot.spread].enumerated() {
    var pixels = [UInt8](repeating: 0, count: 262144)
    var points = [0.0, 0, 390, 844, 195, 422, 390, 844]
    for _ in 0..<998 {
        let w = 1 + random(2000), h = 1 + random(2000)
        points += [random(w), random(h), w, h].map(Double.init)
    }
    var distances = [Double](repeating: 0, count: 1000)
    masks(UInt8(i), &pixels, pixels.count, points, points.count, &distances, distances.count)
    let expected = blot.image.dataProvider!.data! as Data
    for j in 0..<65536 where expected[4*j+3] != pixels[4*j+3] { mismatches += 1 }
    for j in distances.indices {
        let a = 4*j
        let r = blot.reach(from: CGPoint(x: points[a], y: points[a+1]), over: CGSize(width: points[a+2], height: points[a+3]))
        if abs(r - distances[j]) > 1e-8 { mismatches += 1 }
    }
}
let chars = ["a", "🌈", "👩‍👩‍👧", "猫", "é", "\u{0}", "e\u{301}", "\n"]
for _ in 0..<10000 {
    let s = (0..<random(48)).map { _ in chars[random(chars.count)] }.joined()
    let boundaries = Array(s.indices) + [s.endIndex]
    let start = random(boundaries.count)
    let end = start + random(boundaries.count - start)
    let r = boundaries[start]..<boundaries[end]
    let expected = NSRange(r, in: s)
    var length = -1
    let location = ranges(Array(s.utf8), s.utf8.count, s[..<r.lowerBound].utf8.count, s[r].utf8.count, &length)
    if expected != NSRange(location: location, length: length) { mismatches += 1 }
}
import CryptoKit
@_silgen_name("ink_hash")
func digest(_ data: UnsafePointer<UInt8>, _ count: Int, _ out: UnsafeMutablePointer<UInt8>, _ size: Int) -> Bool
@_silgen_name("ink_random")
func fill(_ out: UnsafeMutablePointer<UInt8>, _ size: Int) -> Bool
@_silgen_name("ink_url")
func absolute(_ data: UnsafePointer<UInt8>, _ count: Int) -> Int
for i in 0..<1000 {
    var data = [UInt8](repeating: 0, count: i)
    var out = [UInt8](repeating: 0, count: 32)
    if !fill(&data, i) || !digest(data, i, &out, 32) || out != Array(SHA256.hash(data: Data(data))) { mismatches += 1 }
    let s = "https://example.org/\(chars[random(chars.count)])?q=\(i)"
    if absolute(Array(s.utf8), s.utf8.count) != (URL(string: s)?.absoluteString.utf8.count ?? 0) { mismatches += 1 }
}
@_silgen_name("ink_post") func enqueue()
let received = DispatchSemaphore(value: 0)
let token = NotificationCenter.default.addObserver(forName: .init("InkResult"), object: nil, queue: nil) { note in
    if Thread.isMainThread && note.object as? String == "background result" { received.signal() }
}
DispatchQueue.global().async { enqueue() }
let deadline = Date().addingTimeInterval(3)
while received.wait(timeout: .now()) != .success {
    if Date() > deadline { mismatches += 1; break }
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
}
NotificationCenter.default.removeObserver(token)
print("131072 mask pixels, 2000 reaches, 10000 Unicode ranges, 1000 hashes, 1000 URL lengths, 1 background dispatch, \(mismatches) mismatches")
exit(mismatches == 0 ? 0 : 1)
