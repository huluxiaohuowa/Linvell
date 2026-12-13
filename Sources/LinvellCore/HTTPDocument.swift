import Foundation

public enum HTTPDocument {
    public static func request(in text: String,at cursor: Int) throws -> URLRequest {
        let source = text as NSString
        let separators = try NSRegularExpression(pattern:"(?m)^###.*$")
        var start = 0,end = source.length
        for match in separators.matches(in:text,range:NSRange(location:0,length:source.length)) {
            if match.range.location > cursor { end = match.range.location; break }
            start = NSMaxRange(match.range)
        }
        let lines = source.substring(with:NSRange(location:start,length:end-start)).replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        guard let first = lines.firstIndex(where:{
            let line = $0.trimmingCharacters(in:.whitespaces)
            return !line.isEmpty && !line.hasPrefix("#") && !line.hasPrefix("//")
        }) else { throw URLError(.badURL) }
        let fields = lines[first].split(whereSeparator:{ $0.isWhitespace })
        guard fields.count >= 2,["GET","POST","PUT","PATCH","DELETE","HEAD","OPTIONS"].contains(fields[0].uppercased()),
              let url = URL(string:String(fields[1])),["https","http"].contains(url.scheme?.lowercased()),
              url.host != nil,url.user == nil,url.password == nil else { throw URLError(.badURL) }
        var request = URLRequest(url:url,timeoutInterval:30)
        request.httpMethod = fields[0].uppercased()
        for index in (first+1)..<lines.count {
            let line = lines[index]
            if line.isEmpty {
                let content = lines.dropFirst(index+1).joined(separator:"\n")
                if !content.isEmpty { request.httpBody = Data(content.utf8) }
                break
            }
            guard let colon = line.firstIndex(of:":") else { throw URLError(.badURL) }
            let key = String(line[..<colon])
            guard key.range(of:"^[a-zA-Z0-9_-]+$",options:.regularExpression) != nil,
                  !["host","content-length","transfer-encoding"].contains(key.lowercased()) else { throw URLError(.badURL) }
            request.setValue(String(line[line.index(after:colon)...]).trimmingCharacters(in:.whitespaces),forHTTPHeaderField:key)
        }
        return request
    }
}
