import Foundation
import CryptoKit

public struct LocalHistory {
    public static let shared = LocalHistory(directory:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Linvell/History"))
    public let directory: URL
    public init(directory:URL) { self.directory = directory }
    private static let lock = NSLock()
    private func folder(_ path:String,host:String?) -> URL {
        let digest = SHA256.hash(data:Data(((host ?? "")+"\0"+path).utf8))
        return directory.appendingPathComponent(digest.map { String(format:"%02x",$0) }.joined())
    }
    public func entries(_ path:String,host:String? = nil) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at:folder(path,host:host),includingPropertiesForKeys:nil)
        return (files ?? []).filter { $0.pathExtension == "snapshot" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    public func record(_ data:Data,path:String,host:String? = nil,reason:String) throws {
        guard data.count <= 32*1024*1024 else { throw CocoaError(.fileReadTooLarge) }
        Self.lock.lock(); defer { Self.lock.unlock() }
        let fm = FileManager.default, dir = folder(path,host:host)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let old = entries(path,host:host)
        if let last = old.first, (try? Data(contentsOf:last)) == data { return }
        let name = String(Int64(Date().timeIntervalSince1970*1000000))+"-"+UUID().uuidString
        let file = dir.appendingPathComponent(name+"."+reason.filter { $0.isLetter }+".snapshot")
        try data.write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        var total = data.count
        for (index,url) in old.enumerated() {
            total += (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
            if index >= 29 || total > 64*1024*1024 { try? fm.removeItem(at:url) }
        }
    }
    public func beforeDiscard(root:URL,relative:String) throws {
        let base = root.resolvingSymlinksInPath()
        let url = base.appendingPathComponent(relative).standardizedFileURL
        guard url.path.hasPrefix(base.path+"/"),url.resolvingSymlinksInPath() == url else { throw GitError.invalidPath }
        guard FileManager.default.fileExists(atPath:url.path) else { return }
        let info = try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard info.isRegularFile == true,(info.fileSize ?? 0) <= 32*1024*1024 else { throw GitError.command("Cannot back up this item. Discard cancelled.") }
        try record(Data(contentsOf:url),path:url.path,reason:"Git")
    }
}
