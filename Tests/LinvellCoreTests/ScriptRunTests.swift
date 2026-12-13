import XCTest
@testable import LinvellCore

final class ScriptRunTests: XCTestCase {
    func testInterpretersAndRemoteHome() {
        for (ext,tool) in [("py","python3"),("sh","sh"),("bash","bash"),("zsh","zsh"),("fish","fish")] {
            XCTAssertEqual(RunTasks.scriptCommand(path:"/a b/test."+ext),tool+" '/a b/test."+ext+"'")
        }
        XCTAssertEqual(RunTasks.scriptCommand(path:"~/a b.py"),"python3 \"$HOME\"/'a b.py'")
        for path in ["a.py","/a.py.txt","/a\nb.sh","/a\0.py"] { XCTAssertNil(RunTasks.scriptCommand(path:path)) }
    }

    func testScriptPathIsOneLiteralArgument() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let file = root.appendingPathComponent("a '\u{0301} $(echo x) $HOME \\ b.sh")
        try "printf '%s' \"$0\"".write(to:file,atomically:true,encoding:.utf8)
        let command = try XCTUnwrap(RunTasks.scriptCommand(path:file.path))
        let remote = RunTasks.remoteCommand(directory:root.path,command:command)
        var shells = [URL(fileURLWithPath:"/bin/sh"),URL(fileURLWithPath:"/bin/zsh")]
        if let fish = ToolCommand.executable("fish") { shells.append(fish) }
        for shell in shells {
            for invocation in [command,remote] {
                let result = try ToolCommand.run(shell,arguments:["-c",invocation],directory:nil,environment:["SHELL":shell.path],trimOutput:false)
                XCTAssertTrue(result.succeeded)
                XCTAssertEqual(result.output,file.path)
            }
        }
    }
}
