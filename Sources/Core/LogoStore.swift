import Foundation
import ImageIO
import Observation

/// 公司图标。透明底的图要垫一块底色，不然深色或浅色模式下会看不见。
struct Logo: @unchecked Sendable {
    enum Plate { case none, light, dark }
    let image: CGImage
    let plate: Plate

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
              ] as CFDictionary) else { return nil }
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = px.withUnsafeMutableBytes { buffer in
            guard let c = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        var alpha = 0.0, light = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            alpha += Double(px[i + 3])
            light += 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])
        }
        guard alpha > 0 else { return nil }
        self.image = image
        plate = alpha / Double(n * n) > 250 ? .none : light / alpha > 0.85 ? .dark : .light
    }
}

/// 图标下载一次后存在本机缓存里。
@MainActor @Observable
final class LogoStore {
    private(set) var logos: [String: Logo] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private let folder: URL?
    @ObservationIgnored private let fetch: @Sendable (String) async -> Fetched

    enum Fetched: Sendable { case data(Data), none, failed }

    init(folder: URL?, fetch: @escaping @Sendable (String) async -> Fetched = LogoStore.download) {
        self.folder = folder
        self.fetch = fetch
    }

    /// 期权用正股的图标；看不出代码的（比如中文名）没有。
    nonisolated static func key(_ symbol: String) -> String? {
        let symbol = Instrument.normalize(symbol).symbol
        return Instrument.quoteSymbol(Instrument.option(symbol)?.root ?? symbol)
    }

    func logo(_ symbol: String) -> Logo? { Self.key(symbol).flatMap { logos[$0] } }

    /// online 为 false 时只读本机缓存。
    func load(_ symbol: String, online: Bool) async {
        guard let key = Self.key(symbol), logos[key] == nil else { return }
        let file = folder?.appending(path: key + ".png")
        if let file, let data = try? Data(contentsOf: file), let logo = Logo(data) { logos[key] = logo; return }
        guard online, asked.insert(key).inserted else { return }
        switch await fetch(key) {
        case .data(let data):
            guard let logo = Logo(data) else { return }
            logos[key] = logo
            if let file {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        case .none: break // 这次运行里不再问
        case .failed: asked.remove(key) // 网络不通，下次显示时再试
        }
    }

    @Sendable nonisolated static func download(_ key: String) async -> Fetched {
        guard let path = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-"))),
              let url = URL(string: "https://financialmodelingprep.com/image-stock/\(path).png") else { return .none }
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15)),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        return status == 200 && data.count < 2_000_000 ? .data(data) : status == 404 ? .none : .failed
    }
}
