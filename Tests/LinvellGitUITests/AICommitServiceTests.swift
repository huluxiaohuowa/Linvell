import Foundation
import Testing
@testable import LinvellGitUI

struct AICommitServiceParseTests {
    private func data(_ json: String) -> Data {
        Data(json.utf8)
    }

    @Test func parsesStandardOpenAIResponse() throws {
        let json = """
        {"choices":[{"message":{"role":"assistant","content":"```\\nfeat(ui): 优化状态徽标\\n```"}}]}
        """
        #expect(try AICommitService.parseContent(from: data(json)) == "feat(ui): 优化状态徽标")
    }

    @Test func unwrapsGatewayBodyEnvelope() throws {
        let json = """
        {"body":{"choices":[{"message":{"role":"assistant","content":"OK"}}]},"headers":{"CF-RAY":"x"},"status_code":200}
        """
        #expect(try AICommitService.parseContent(from: data(json)) == "OK")
    }

    @Test func preservesLongAPIErrorForEnvelopeNon2xxStatus() {
        let message = String(repeating: "请求受限", count: 60) + "，请稍后重试。"
        let json = """
        {"body":{"error":{"message":"\(message)"}},"headers":{},"status_code":429}
        """
        do {
            _ = try AICommitService.parseContent(from: data(json))
            Issue.record("应抛出接口错误")
        } catch let AICommitError.apiError(details) {
            #expect(details.contains("429"))
            #expect(details.contains(message))
        } catch {
            Issue.record("错误类型不符：\(error)")
        }
    }

    @Test func preservesLongMultilineHTTPErrorAndRedactsAPIKey() {
        let key = "test-key"
        let longLine = String(repeating: "模型未指定。", count: 60)
        let body = "\(longLine)\nAuthorization: Bearer \(key)\n请求 ID：test-request"
        do {
            _ = try AICommitService.parseContent(from: data(body), statusCode: 400, apiKey: key)
            Issue.record("应抛出接口错误")
        } catch let AICommitError.apiError(details) {
            #expect(details.contains("400"))
            #expect(details.hasSuffix("\n\(longLine)\nAuthorization: Bearer [REDACTED]\n请求 ID：test-request"))
            #expect(!details.contains(key))
        } catch {
            Issue.record("错误类型不符：\(error)")
        }
    }

    @Test func throwsForMissingChoicesAndEmptyContent() {
        #expect(throws: (any Error).self) {
            try AICommitService.parseContent(from: data("{\"error\":\"bad\"}"))
        }
        #expect(throws: (any Error).self) {
            try AICommitService.parseContent(from: data("{\"choices\":[]}"))
        }
        #expect(throws: (any Error).self) {
            try AICommitService.parseContent(from: data("{\"choices\":[{\"message\":{\"content\":null}}]}"))
        }
    }

    @Test func recognizesBuiltInPromptsAcrossLineEndings() {
        for prompt in [AIConfig.defaultSystemPromptZh, AIConfig.defaultSystemPromptEn] {
            for separator in ["\n", "\r\n", "\r"] {
                let text = prompt.replacingOccurrences(of: "\n", with: separator)
                #expect(AIConfig.isBuiltInDefaultSystemPrompt(text))
                #expect(!AIConfig.isBuiltInDefaultSystemPrompt(text + "\ncustom"))
            }
        }
    }

    @Test func explicitCommitLanguageIsIncludedInTheRequest() {
        let diff = "diff --git a/b b/b"
        let zh = AICommitService.commitUserPrompt(for: diff, language: .zhHans, explicitLanguage: true)
        let en = AICommitService.commitUserPrompt(for: diff, language: .en, explicitLanguage: true)
        #expect(zh.contains("简体中文") && zh.hasSuffix(diff))
        #expect(en.contains("in English") && en.hasSuffix(diff))
    }

    @Test func localizesCommitAndConnectionTestPromptsByLanguage() {
        let diff = "diff --git a/a.swift b/a.swift"
        let zhUser = AICommitService.commitUserPrompt(for: diff, language: .zhHans)
        let enUser = AICommitService.commitUserPrompt(for: diff, language: .en)
        #expect(zhUser.contains("请根据以下 git diff") && zhUser.hasSuffix(diff))
        #expect(enUser.contains("Generate a commit message") && enUser.hasSuffix(diff))
        #expect(!enUser.contains("请根据"))

        let zhTest = AICommitService.connectionTestPrompts(for: .zhHans)
        let enTest = AICommitService.connectionTestPrompts(for: .en)
        #expect(zhTest.system.contains("连通性测试") && zhTest.user.contains("OK"))
        #expect(enTest.system.contains("connectivity test") && enTest.user.contains("OK"))
    }
}

struct AIModelListTests {
    private func models(baseURL: String, apiKey: String = "") async throws -> [String] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelListStub.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        return try await AICommitService.listModels(config: AIConfig(baseURL: baseURL, apiKey: apiKey), session: session)
    }

    @Test func requestsAccountModelsFromChatEndpoint() async throws {
        let result = try await models(baseURL: "https://gitx.test/proxy/v1/chat/completions/", apiKey: " test-key ")
        #expect(result == ["chat-a", "chat-b"])
    }

    @Test func listsLocalModelsWithoutAPIKey() async throws {
        let result = try await models(baseURL: "http://localhost:11434/v1/")
        #expect(result == ["local:latest"])
    }

    @Test func acceptsEmptyListAndRejectsInvalidModelIDs() async throws {
        #expect(try await models(baseURL: "https://gitx.test/v1?case=empty") == [])
        await #expect(throws: AICommitError.self) {
            try await models(baseURL: "https://gitx.test/v1?case=invalid")
        }
    }

    @Test func preservesAuthenticationErrorAndRedactsKey() async {
        do {
            _ = try await models(baseURL: "https://gitx.test/v1", apiKey: "wrong-key")
            Issue.record("应返回鉴权错误")
        } catch {
            #expect(error.localizedDescription.contains("401"))
            #expect(error.localizedDescription.contains("[REDACTED]"))
            #expect(!error.localizedDescription.contains("wrong-key"))
        }
    }

    @Test func rejectsCompletionWithoutSelectedModel() async {
        do {
            _ = try await AICommitService.testConnection(config: AIConfig())
            Issue.record("未选模型时不应发出请求")
        } catch AICommitError.missingModel {
        } catch {
            Issue.record("错误类型不符：\(error)")
        }
    }
}

private final class ModelListStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, request.httpMethod == "GET" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let authorization = request.value(forHTTPHeaderField: "Authorization")
        let result: (Int, String)
        switch (url.absoluteString, authorization) {
        case ("https://gitx.test/proxy/v1/models", "Bearer test-key"):
            result = (200, #"{"body":{"data":[{"id":"chat-b"},{"id":"chat-a"},{"id":"chat-b"}]},"status_code":200}"#)
        case ("http://localhost:11434/v1/models", nil):
            result = (200, #"{"data":[{"id":"local:latest"}]}"#)
        case ("https://gitx.test/v1/models?case=empty", nil):
            result = (200, #"{"data":[]}"#)
        case ("https://gitx.test/v1/models?case=invalid", nil):
            result = (200, #"{"data":[{"id":" "}]}"#)
        case ("https://gitx.test/v1/models", "Bearer wrong-key"):
            result = (401, #"{"error":{"message":"Invalid token: wrong-key"}}"#)
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: result.0, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
