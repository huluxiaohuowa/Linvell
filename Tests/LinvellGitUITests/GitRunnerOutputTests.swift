import Foundation
import Testing
@testable import LinvellGitUI

struct GitRunnerOutputTests {
    @Test(arguments: 0..<16)
    func drainsBothStreamsForFastCommands(_ index: Int) async throws {
        let path = FileManager.default.temporaryDirectory.path
        let args = ["-c", "printf out-$1; printf err-$1 >&2", "test", String(index)]
        let text = try await GitRunner.shared.run(args:args,in:path,executableOverride:"/bin/sh")
        #expect(text.stdout == "out-\(index)")
        #expect(text.stderr == "err-\(index)")
        let raw = try await GitRunner.shared.runRawData(args:args,in:path,executableOverride:"/bin/sh")
        #expect(raw.stdoutData == Data("out-\(index)".utf8))
        #expect(raw.stderr == "err-\(index)")
    }
}
