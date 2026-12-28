import Foundation

/// Folder structure of a torrent, built once from its flat file list.
final class FileNode: Identifiable {
    let id: String
    let name: String
    fileprivate(set) var size: Int64
    /// Indices of every file at or below this node.
    fileprivate(set) var files: [Int]
    fileprivate(set) var children: [FileNode]?

    fileprivate init(id: String, name: String, size: Int64 = 0, files: [Int] = [], children: [FileNode]? = nil) {
        (self.id, self.name, self.size, self.files, self.children) = (id, name, size, files, children)
    }

    static func build(_ files: [EngineFile]) -> [FileNode] {
        let root = FileNode(id: "", name: "", children: [])
        var folders: [String: FileNode] = ["": root]
        for file in files where !file.isPadding {
            let parts = file.path.split(separator: "/").map(String.init)
            var path = "", parent = root
            for part in parts.dropLast() {
                path += "/" + part
                if let known = folders[path] { parent = known } else {
                    let node = FileNode(id: path, name: part, children: [])
                    parent.children?.append(node)
                    folders[path] = node
                    parent = node
                }
                parent.size += file.size
                parent.files.append(file.index)
            }
            let leaf = FileNode(id: "\(path)/\(parts.last ?? "")#\(file.index)", name: parts.last ?? file.path, size: file.size, files: [file.index])
            parent.children?.append(leaf)
        }
        for node in folders.values {
            node.children?.sort { a, b in
                (a.children != nil) != (b.children != nil) ? a.children != nil
                    : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        // A lone wrapper folder says nothing the title does not.
        if let only = root.children, only.count == 1, let inner = only[0].children { return inner }
        return root.children ?? []
    }
}
