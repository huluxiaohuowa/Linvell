import WebKit
import LinvellCore

enum MarkdownTools {
    static func asset(_ name: String) -> String {
        var url = Bundle.main.resourceURL!.appendingPathComponent("Markdown/"+name)
        #if DEBUG
        if !FileManager.default.fileExists(atPath:url.path) {
            url = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Markdown/"+name)
        }
        #endif
        return (try? String(contentsOf:url,encoding:.utf8)) ?? ""
    }
    static func edit(_ body: Any,text: String,revision: Int) -> (NSRange,String)? {
        guard let input = body as? [String:Any],input["revision"] as? Int == revision,
              let start = input["start"] as? Int,let length = input["length"] as? Int,
              let before = input["before"] as? String,!before.isEmpty,let after = input["after"] as? String,
              start >= 0,length > 0,start <= text.utf16.count,length <= text.utf16.count-start else { return nil }
        let source = text as NSString,block = NSRange(location:start,length:length)
        let range = source.range(of:before,options:.literal,range:block)
        guard range.location != NSNotFound,Range(range,in:text) != nil,
              source.range(of:before,options:[.backwards,.literal],range:block) == range else { return nil }
        return (range,after)
    }
}
