import AppKit
import AVFoundation
import CryptoKit

/// Real-episode films: found on this Mac when the engine runs here, else fetched once and cached.
enum Films {
    static func local(_ film: Film, root: String?, engine: Engine?, runId: String) async -> URL? {
        if let root {
            let path = "\(root)/\(film.path)"
            if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        }
        guard let engine else { return nil }
        let name = SHA256.hash(data: Data("\(runId)/\(film.path)".utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        let cached = AppPaths.films.appendingPathComponent("\(name).mp4")
        if FileManager.default.fileExists(atPath: cached.path) { return cached }
        guard let data = try? await engine.data(engine.fileURL(runId, film.path), timeout: 120) else { return nil }
        try? data.write(to: cached)
        return cached
    }

    /// `count` frames spread over `[from, to]` of the film (fractions of its length), as JPEG.
    static func frames(_ url: URL, count: Int, from: Double = 0, to: Double = 1, width: CGFloat = 640) async -> [(Double, Data)] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: width, height: width)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        let lo = max(0, min(from, 1)) * duration, hi = max(0, min(to, 1)) * duration
        let n = max(1, min(count, 16))
        var out: [(Double, Data)] = []
        for i in 0..<n {
            let t = n == 1 ? (lo + hi) / 2 : lo + (hi - lo) * Double(i) / Double(n - 1)
            let time = CMTime(seconds: min(t, duration - 0.05), preferredTimescale: 600)
            guard let (image, _) = try? await generator.image(at: time) else { continue }
            let rep = NSBitmapImageRep(cgImage: image)
            if let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) {
                out.append((t, jpeg))
            }
        }
        return out
    }
}
