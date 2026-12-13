import Foundation

public struct RunTask: Codable {
    public let label: String
    public let command: String
    public init(label: String,command: String) { self.label = label; self.command = command }
}
public enum RunTasks {
    public static func python(at root: URL) -> URL? {
        let fm = FileManager.default
        for name in [".venv","venv",".conda","env",""] {
            let prefix = root.appendingPathComponent(name)
            guard ["pyvenv.cfg","conda-meta"].contains(where:{ fm.fileExists(atPath:prefix.appendingPathComponent($0).path) }) else { continue }
            for file in ["bin/python","bin/python3"] {
                let url = prefix.appendingPathComponent(file)
                if fm.isExecutableFile(atPath:url.path) { return url }
            }
        }
        return nil
    }

    public static func scriptCommand(path: String) -> String? {
        guard path.hasPrefix("/") || path.hasPrefix("~/"),
              path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        let interpreter: String
        switch (path as NSString).pathExtension.lowercased() {
        case "py": interpreter = "python3"
        case "sh": interpreter = "sh"
        case "bash": interpreter = "bash"
        case "zsh": interpreter = "zsh"
        case "fish": interpreter = "fish"
        default: return nil
        }
        return interpreter+" "+directoryExpression(path)
    }

    public static func discover(at root: URL) -> [RunTask] {
        var tasks: [RunTask] = []
        if let data = try? Data(contentsOf:root.appendingPathComponent("package.json")),let object = try? JSONSerialization.jsonObject(with:data) as? [String:Any],let scripts = object["scripts"] as? [String:String] {
            tasks += scripts.keys.sorted().map { RunTask(label:"npm: "+$0,command:"npm run "+SSHRemote.quote($0)) }
        }
        if let data = try? Data(contentsOf:root.appendingPathComponent(".vscode/tasks.json")),let object = try? JSONSerialization.jsonObject(with:data) as? [String:Any],let entries = object["tasks"] as? [[String:Any]] {
            for entry in entries {
                guard let command = entry["command"] as? String,let label = entry["label"] as? String else { continue }
                guard entry["dependsOn"] == nil,entry["options"] == nil,
                      entry["args"] == nil || entry["args"] is [String] else { continue }
                let arguments = entry["args"] as? [String] ?? []
                guard !command.contains("${"),!arguments.contains(where:{ $0.contains("${") }) else { continue }
                let args = arguments.map(SSHRemote.quote).joined(separator:" ")
                let executable = (entry["type"] as? String) == "process" ? SSHRemote.quote(command) : command
                tasks.append(RunTask(label:label,command:executable+(args.isEmpty ? "" : " "+args)))
            }
        }
        if FileManager.default.fileExists(atPath:root.appendingPathComponent("Package.swift").path) { tasks += [RunTask(label:"Swift: run",command:"swift run"),RunTask(label:"Swift: test",command:"swift test")] }
        if FileManager.default.fileExists(atPath:root.appendingPathComponent("Makefile").path) { tasks.append(RunTask(label:"Make",command:"make")) }
        return tasks
    }
    public static func directoryExpression(_ path: String) -> String {
        if path == "~" { return "\"$HOME\"" }
        if path.hasPrefix("~/") { return "\"$HOME\"/"+SSHRemote.quote(String(path.dropFirst(2))) }
        return SSHRemote.quote(path)
    }
    public static func remoteCommand(directory: String,command: String) -> String {
        // Only the selected user shell should read login startup files.
        "/bin/sh -c "+SSHRemote.quote("cd -- "+directoryExpression(directory)+" && exec \"${SHELL:-/bin/sh}\" -lc "+SSHRemote.quote(command))
    }
    public static func remoteShell(directory: String,projectPython: Bool = false) -> String {
        let select = projectPython ? #"""
        for d in .venv venv .conda env .; do
          if [ -f "$d/pyvenv.cfg" ] || [ -d "$d/conda-meta" ]; then
            if [ -x "$d/bin/python" ] || [ -x "$d/bin/python3" ]; then
              export PATH="$PWD/$d/bin:$PATH"
              if [ -d "$d/conda-meta" ]; then export CONDA_PREFIX="$PWD/$d"; else export VIRTUAL_ENV="$PWD/$d"; fi
              break
            fi
          fi
        done
        """#+"\n" : ""
        return "/bin/sh -c "+SSHRemote.quote("cd -- "+directoryExpression(directory)+" || exit 1; "+select+"exec \"${SHELL:-/bin/sh}\" -l")
    }
}
