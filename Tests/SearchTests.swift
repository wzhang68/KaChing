import AppKit
import Foundation
import Testing

@MainActor struct SearchTests {
    @Test func parsesTencent() {
        let reply = #"v_hint="us~nvda.oq~\u82f1\u4f1f\u8fbe~ywd~GP^us~brk.b.n~\u4f2f\u514b\u5e0c\u5c14b~bkxeb~GP^hk~00700~\u817e\u8baf\u63a7\u80a1~txkg~GP^sh~000847~\u817e\u8baf\u6d4e\u5b89~txja~ZS^hk~13005~x~x~QZ^jj~007005~x~x~KJ^sh~600519~\u8d35\u5dde\u8305\u53f0~gzmt~GP-A^sh~513500~\u6807\u666e500ETF~x~QDII-ETF^us~sofi.oq~sofi technologies, inc~*~GP^us~nvdy.am~\u82f1\u4f1f\u8fbeetfyieldmax~x~GP""#
        let list = SymbolSearch.parseTencent(Data(reply.utf8))
        #expect(list.map(\.symbol) == ["NVDA", "BRK.B", "00700", "600519", "513500", "SOFI", "NVDY"])
        #expect(list.map(\.market) == ["美股", "美股", "港股", "沪市", "沪市", "美股", "美股"])
        #expect(list[0].name == "英伟达" && list[5].name == "Sofi Technologies, Inc" && list[6].name == "英伟达ETF yieldmax")
        #expect(SymbolSearch.parseTencent(Data(#"v_hint="N";"#.utf8)).isEmpty)
        #expect(SymbolSearch.parseTencent(Data("<html>".utf8)).isEmpty)
        #expect(SymbolSearch.parseTencent(Data(#"""#.utf8)).isEmpty)
    }

    @Test func parsesYahoo() {
        let reply = #"{"quotes":[{"symbol":"NVDA","longname":"NVIDIA Corporation","quoteType":"EQUITY"},{"symbol":"SNVDA=F","quoteType":"FUTURE"},{"symbol":"NVDA.TO","quoteType":"EQUITY"},{"symbol":"0700.HK","shortname":"TENCENT","quoteType":"EQUITY"},{"symbol":"BRK-B","quoteType":"EQUITY"},{"symbol":"000001.SS","quoteType":"EQUITY"},{"name":"私有公司"}]}"#
        let list = SymbolSearch.parseYahoo(Data(reply.utf8))
        // 000001 默认当作深市，沪市的要带后缀。
        #expect(list.map(\.symbol) == ["NVDA", "00700", "BRK.B", "000001.SH"])
        #expect(list[1].name == "TENCENT")
    }

    @Test func exactCodeComesFirst() {
        let list = ["NVDY", "NVDA", "NVDY", "00700"].map { Listing(symbol: $0, name: "", market: "") }
        #expect(SymbolSearch.rank(list, "nvda").map(\.symbol) == ["NVDA", "NVDY", "00700"])
        #expect(SymbolSearch.rank(list, "700.hk").first?.symbol == "00700")
        #expect(SymbolSearch.rank(list, "腾讯").map(\.symbol) == ["NVDY", "NVDA", "00700"])
    }

    private func png(_ color: NSColor, filled: Bool) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 100, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        (filled ? NSRect(x: 0, y: 0, width: 100, height: 100) : NSRect(x: 20, y: 20, width: 60, height: 60)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    @Test func picksPlate() {
        #expect(Logo(png(.white, filled: false))?.plate == .dark)
        #expect(Logo(png(.black, filled: false))?.plate == .light)
        #expect(Logo(png(.orange, filled: true))?.plate == Logo.Plate.none)
        #expect(Logo(Data("Not found".utf8)) == nil)
    }

    @Test func logoKeys() {
        #expect(["NVDA", "AAPL 270115 C250", "00700", "600519", "BRK.B", "贵州茅台"].map(LogoStore.key)
                == ["NVDA", "AAPL", "0700.HK", "600519.SS", "BRK-B", nil])
    }

    private actor Log {
        var asked: [String] = []
        func add(_ s: String) { asked.append(s) }
    }

    @Test func cachesLogos() async {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = png(.red, filled: true), log = Log()
        let make = { LogoStore(folder: folder) { key in
            await log.add(key)
            return key == "AAPL" ? .data(data) : key == "DOWN" ? .failed : .none
        } }
        let first = make()
        await first.load("AAPL", online: false)
        #expect(await log.asked.isEmpty && first.logo("AAPL") == nil)
        for s in ["AAPL", "AAPL 270115 C250", "ZZZ", "ZZZ", "DOWN", "DOWN"] { await first.load(s, online: true) }
        #expect(await log.asked == ["AAPL", "ZZZ", "DOWN", "DOWN"])
        let second = make()
        await second.load("AAPL", online: false) // 关掉联网也能用缓存
        #expect(second.logo("AAPL") != nil)
    }
}
