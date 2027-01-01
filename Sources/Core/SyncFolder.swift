import Foundation

/// 通过一个共享文件夹（比如 iCloud 云盘）同步。
/// 每台设备只写自己的文件、读取所有人的文件，所以不会出现写冲突。
enum SyncFolder {
    struct Result<T: SyncRecord> {
        var records: [T]
        /// 读不出来的文件名（还没下载完、或内容损坏）。
        var unreadable: [String] = []
    }

        /// kind 是文件名前缀，每种记录各自一组文件。
    static func exchange<T: SyncRecord>(_ local: [T], kind: String, folder: URL, deviceID: String) throws -> Result<T> {
        let mine = "\(kind)-\(deviceID).json"
        var lists = [local]
        var unreadable: [String] = []
        var existing: Data?

        for name in try names(in: folder, kind: kind) {
            do {
                let data = try read(folder.appendingPathComponent(name))
                if name == mine { existing = data }
                let records: [T] = try Records.decode(data)
                lists.append(records)
            } catch {
                unreadable.append(name)
            }
        }

        let merged = Records.merge(lists)
        let data = try Records.encode(merged)
        if data != existing { try write(data, to: folder.appendingPathComponent(mine)) }
        return Result(records: merged, unreadable: unreadable)
    }

    private static func names(in folder: URL, kind: String) throws -> [String] {
        let all = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let real = all.map { name -> String in
            // iCloud 未下载的文件显示为 ".xxx.json.icloud"，还原成真实文件名。
            guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return name }
            return String(name.dropFirst().dropLast(".icloud".count))
        }
        return Set(real).filter { $0.hasPrefix(kind + "-") && $0.hasSuffix(".json") }.sorted()
    }

    /// 协调读取会让 iCloud 先把文件下载下来。
    private static func read(_ url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Swift.Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, error: &coordinationError) { actual in
            result = Swift.Result { try Data(contentsOf: actual) }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }

    private static func write(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var result: Swift.Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { actual in
            result = Swift.Result { try data.write(to: actual, options: .atomic) }
        }
        if let coordinationError { throw coordinationError }
        try result!.get()
    }
}
