import Foundation

struct SourcetreeImportItem: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let groupName: String?
    let existsOnDisk: Bool
}

enum SourcetreeImporter {
    static var defaultPlistURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/SourceTree/browser.plist")
    }

    static func canImport() -> Bool {
        FileManager.default.fileExists(atPath: defaultPlistURL.path)
    }

    static func loadItems(from url: URL = defaultPlistURL) throws -> [SourcetreeImportItem] {
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.binary
        let plistObj = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)

        // Convert to XML plist and rename CF$UID so PropertyListSerialization does not re-hydrate it
        // back into an opaque CFKeyedArchiverUID object.
        let xmlData = try PropertyListSerialization.data(fromPropertyList: plistObj, format: .xml, options: 0)
        guard let xmlString = String(data: xmlData, encoding: .utf8) else {
            return []
        }
        let patchedXML = xmlString.replacingOccurrences(of: "<key>CF$UID</key>", with: "<key>__UID__</key>")
        guard let rootDict = try PropertyListSerialization.propertyList(from: Data(patchedXML.utf8), options: [], format: nil) as? [String: Any],
              let objects = rootDict["$objects"] as? [Any],
              let top = rootDict["$top"] as? [String: Any] else {
            return []
        }

        func uidIndex(_ value: Any?) -> Int? {
            guard let dict = value as? [String: Any] else { return nil }
            if let num = dict["__UID__"] as? Int {
                return num
            }
            if let num = dict["__UID__"] as? NSNumber {
                return num.intValue
            }
            return nil
        }

        func resolve(_ value: Any?) -> Any? {
            if let idx = uidIndex(value), idx >= 0, idx < objects.count {
                return objects[idx]
            }
            return value
        }

        func stringValue(_ value: Any?) -> String? {
            let resolved = resolve(value)
            guard let str = resolved as? String, str != "$null" else { return nil }
            return str
        }

        var items: [SourcetreeImportItem] = []
        var visitedPaths = Set<String>()

        func walkNode(_ nodeAny: Any?, groupName: String?) {
            guard let node = resolve(nodeAny) as? [String: Any] else { return }
            let isLeaf = (resolve(node["isLeaf"]) as? Bool) ?? ((resolve(node["isLeaf"]) as? Int) == 1)
            let name = stringValue(node["name"]) ?? ""
            let path = stringValue(node["path"])

            if isLeaf, let path, !path.isEmpty {
                if !visitedPaths.contains(path) {
                    visitedPaths.insert(path)
                    let displayName = name.isEmpty ? (path as NSString).lastPathComponent : name
                    items.append(SourcetreeImportItem(
                        name: displayName,
                        path: path,
                        groupName: groupName,
                        existsOnDisk: FileManager.default.fileExists(atPath: path)
                    ))
                }
            } else {
                let nextGroup = name.isEmpty ? groupName : name
                if let childrenObj = resolve(node["children"]) as? [String: Any],
                   let nsObjects = childrenObj["NS.objects"] as? [Any] {
                    for child in nsObjects {
                        walkNode(child, groupName: nextGroup)
                    }
                }
            }
        }

        if let rootRef = top["root"] ?? top.values.first {
            let rootObj = resolve(rootRef)
            if let arrayContainer = rootObj as? [String: Any],
               let nsObjects = arrayContainer["NS.objects"] as? [Any] {
                for entry in nsObjects {
                    walkNode(entry, groupName: nil)
                }
            } else {
                walkNode(rootRef, groupName: nil)
            }
        }

        return items
    }
}
