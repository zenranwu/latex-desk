import Foundation

// The real executable lookup is deliberately absent from this test binary.
enum CodexSetup {
    static func cli() throws -> String { CommandLine.arguments[1] + "/cli" }
}

private final class Stub: URLProtocol {
    static var requests = 0
    static var redirects = 0
    static var mode = "ok"
    static var expected: URL!
    static var authorization: String?
    static var format = "responses"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests += 1
        let url = request.url!
        precondition(url == Self.expected, "Unexpected endpoint or redirect")
        if url.path.hasSuffix("/v1/models") {
            precondition(request.httpMethod == "GET" && request.httpBody == nil && request.httpBodyStream == nil)
            precondition(request.value(forHTTPHeaderField: "Authorization") == Self.authorization)
            if Self.format == "messages" {
                precondition(request.value(forHTTPHeaderField: "x-api-key") == "key-compatible")
                precondition(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            }
            reply(url)
            return
        }
        precondition(request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == Self.authorization)
        let body: [String: Any]
        if let data = request.httpBody {
            body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        } else {
            let stream = request.httpBodyStream!
            stream.open()
            defer { stream.close() }
            body = try! JSONSerialization.jsonObject(with: stream) as! [String: Any]
        }
        precondition(body["model"] as? String == "demo")
        let chat = Self.format == "chat"
        if Self.format == "messages" {
            precondition(request.value(forHTTPHeaderField: "x-api-key") == "key-compatible")
            precondition(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            precondition(body["system"] as? String == "rewrite")
            precondition(body["max_tokens"] as? Int == 4096)
            precondition(body["messages"] as? [[String: String]] == [["role": "user", "content": "sensitive"]])
        } else if chat {
            let messages = body["messages"] as! [[String: String]]
            precondition(messages == [["role": "system", "content": "rewrite"], ["role": "user", "content": "sensitive"]])
            precondition(body["tools"] == nil)
        } else {
            precondition(body["store"] as? Bool == false && body["tool_choice"] as? String == "none")
            precondition((body["tools"] as? [Any])?.isEmpty == true)
            precondition(body["input"] as? String == "sensitive" && body["instructions"] as? String == "rewrite")
        }
        reply(url)
    }
    private func reply(_ url: URL) {
        if Self.mode == "hang" { return }
        if Self.mode == "redirect" {
            let target = URL(string: "https://elsewhere.invalid/redirect")!
            let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: ["Location":target.absoluteString])!
            Self.redirects += 1
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            return
        }
        let code = Int(Self.mode) ?? 200
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let payload: String
        switch Self.mode {
        case "models":
            payload = #"{"data":[{"id":"translator-1"},{"id":"lab/demo:v2"},{"id":"translator-1"},{"id":"bad name"},{"id":"bad\n"},{"id":"../invalid"},{"id":"key-compatible"},{"id":"<private>"},{"not":"an id"}]}"#
        case "oversize": payload = #"{"data":[{"id":"demo"}],"extra":""# + String(repeating: "x", count: 300000) + #""}"#
        case "malformed": payload = "sensitive"
        case "truncated": payload = #"{"status":"incomplete","output":[{"type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"sensitive"}]}]}"#
        case "short": payload = #"{"choices":[{"finish_reason":"length","message":{"role":"assistant","content":"sensitive"}}]}"#
        case "ok" where Self.format == "chat": payload = #"{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"chat answer"}}]}"#
        case "ok" where Self.format == "messages":
            payload = #"{"type":"message","role":"assistant","stop_reason":"end_turn","content":[{"type":"thinking","thinking":"sensitive"},{"type":"text","text":"messages answer"}]}"#
        case "ok": payload = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"api "},{"type":"output_text","text":"answer"}]}]}"#
        default: payload = #"{"error":{"message":"sensitive"}}"#
        }
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main enum WriterProbe {
    static func main() throws {
        typealias Provider = CodexWriter.Provider
        let root = CommandLine.arguments[1]
        precondition(root.hasPrefix("/private/tmp/latex-writer.") && ProcessInfo.processInfo.environment["CODEX_HOME"] == root)
        let fm = FileManager.default
        let started = root + "/started"
        func awaitResult(_ expected: String?, launch: (@escaping (Result<String, Error>) -> Void) -> Void) {
            var received = false
            launch { result in
                precondition(Thread.isMainThread && !received)
                received = true
                switch result {
                case .success(let text): precondition(text == expected, "Unexpected text")
                case .failure(let error):
                    precondition(expected == nil, error.localizedDescription)
                    precondition(!error.localizedDescription.contains("sensitive"))
                }
            }
            let limit = Date().addingTimeInterval(4)
            while !received {
                precondition(Date() < limit)
                RunLoop.main.run(until: Date().addingTimeInterval(0.015))
            }
        }
        func mode(_ value: String) throws {
            try value.write(toFile: root + "/mode", atomically: true, encoding: .utf8)
        }
        func request(_ provider: Provider, _ expected: String?, timeout: TimeInterval = 2,
                     cancel: Bool = false, input: String = "sensitive", missing: Bool = false, project: Bool = false) {
            let writer = CodexWriter(timeout: timeout, keySource: { route in
                if missing { return nil }
                switch route {
                case .codex: fatalError("CLI path read a key")
                case .api: return "key-official"
                case .compatible: return "key-compatible"
                }
            }, transport: Stub.self)
            awaitResult(expected) { completion in
                let send = project ? writer.projectStep : writer.generate
                send(provider, "demo", "rewrite", input, completion)
                if cancel { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { writer.cancel() } }
            }
        }
        try mode("badlogin")
        awaitResult(nil, launch: CodexWriter.checkLogin)
        request(.codex, nil)
        precondition(!fm.fileExists(atPath: started))
        try mode("ok")
        awaitResult("Signed in with ChatGPT", launch: CodexWriter.checkLogin)
        request(.codex, "final answer")
        request(.codex, "final answer", project: true)
        let cwd = try String(contentsOfFile: started, encoding: .utf8).trimmingCharacters(in: .newlines)
        precondition(!cwd.isEmpty && !fm.fileExists(atPath: cwd))
        for value in ["incomplete", "failure", "early"] {
            try mode(value)
            request(.codex, nil, input: String(repeating: "sensitive", count: value == "early" ? 80000 : 1))
        }
        try mode("hang")
        request(.codex, nil, timeout: 0.35, input: String(repeating: "sensitive", count: 80000))
        request(.codex, nil, cancel: true)
        precondition(Stub.requests == 0)
        let examples = [
            ("https://api.example.invalid", "chat", "https://api.example.invalid/v1/chat/completions"),
            ("https://api.example.invalid/path/v1/", "responses", "https://api.example.invalid/path/v1/responses"),
            ("https://api.example.invalid/custom", "chat", "https://api.example.invalid/custom"),
            ("http://localhost:1234/v1", "chat", "http://localhost:1234/v1/chat/completions"),
            ("http://127.0.0.1", "responses", "http://127.0.0.1/v1/responses"),
            ("http://[::1]", "responses", "http://[::1]/v1/responses")
        ]
        for (value, type, expected) in examples {
            let address = try CodexWriter.endpoint(value, format: type)
            precondition(address.absoluteString == expected)
        }
        for bad in ["file:///tmp/test", "http://api.example.invalid", "http://localhost.evil.invalid",
                    "https://user:pw@example.org", "https://x?k=foo", "https://x#foo", "https://x:84444",
                    "https://x\\@other.com", "bad URL"] {
            precondition((try? CodexWriter.endpoint(bad, format: "chat")) == nil)
        }
        Stub.expected = URL(string: "https://api.openai.com/v1/responses")
        Stub.authorization = "Bearer key-official"
        request(.api, nil, missing: true)
        request(.compatible(URL(string: "https://api.deepseek.com/chat/completions")!, "chat"), nil, missing: true)
        precondition(Stub.requests == 0)
        request(.api, "api answer")
        request(.api, "api answer", project: true)
        for mode in ["401", "429", "500", "malformed", "truncated", "redirect"] {
            Stub.mode = mode
            request(.api, nil)
        }
        precondition(Stub.redirects == 1)
        Stub.mode = "hang"
        request(.api, nil, timeout: 0.25)
        request(.api, nil, cancel: true)
        Stub.mode = "ok"
        Stub.authorization = "Bearer key-compatible"
        request(.compatible(Stub.expected, "responses"), "api answer")
        request(.compatible(Stub.expected, "responses"), "api answer", project: true)
        Stub.expected = try CodexWriter.endpoint("https://api.example.invalid/v1", format: "chat")
        Stub.format = "chat"
        let customEndpoint = Stub.expected
        Stub.expected = URL(string: "https://api.deepseek.com/chat/completions")!
        request(.compatible(Stub.expected, "chat"), "chat answer")
        request(.compatible(Stub.expected, "chat"), "chat answer", project: true)
        Stub.expected = customEndpoint
        request(.compatible(Stub.expected, "chat"), "chat answer")
        Stub.authorization = nil
        request(.compatible(Stub.expected, "chat"), "chat answer", missing: true)
        Stub.mode = "short"
        request(.compatible(Stub.expected, "chat"), nil, missing: true)
        Stub.mode = "ok"
        Stub.format = "messages"
        Stub.expected = try CodexWriter.endpoint("https://api.example.invalid/v1", format: "messages")
        precondition(Stub.expected.absoluteString == "https://api.example.invalid/v1/messages")
        request(.compatible(Stub.expected, "messages"), "messages answer")
        request(.compatible(Stub.expected, "messages"), "messages answer", project: true)
        let count = Stub.requests
        func models(_ address: String, _ format: String, mode: String, expected: [String]? = nil) {
            let saved = URL(string: address)!
            Stub.format = format
            Stub.authorization = format == "messages" ? nil : "Bearer key-compatible"
            Stub.mode = mode
            let writer = CodexWriter(timeout: 0.45, keySource: { provider in
                guard case .compatible(let actual, let type) = provider else { fatalError("Wrong key account") }
                precondition(actual == saved && type == format)
                return "key-compatible"
            }, transport: Stub.self)
            var complete = false
            writer.listModels(for: .compatible(saved, format)) { result in
                precondition(Thread.isMainThread)
                switch result {
                case .success(let names): precondition(names == expected)
                case .failure(let error): precondition(expected == nil && !error.localizedDescription.contains("sensitive"))
                }
                complete = true
            }
            let deadline = Date().addingTimeInterval(2)
            while !complete {
                precondition(Date() < deadline)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        let sample = ["lab/demo:v2", "translator-1"]
        let gateway = "https://api.example.invalid:8443/tenant/team/v1"
        Stub.expected = URL(string: gateway + "/models")
        for bad in ["http://localhost/v1/chat/completions", "https://api.example.invalid/api",
                    "https://api.example.invalid/%2e%2e/v1/chat/completions", gateway + "/responses"] {
            models(bad, "chat", mode: "models")
        }
        precondition(Stub.requests == count)
        models(gateway + "/chat/completions", "chat", mode: "models", expected: sample)
        models(gateway + "/responses", "responses", mode: "models", expected: sample)
        models(gateway + "/messages", "messages", mode: "models", expected: sample)
        for mode in ["404", "malformed", "oversize", "redirect", "hang"] {
            models(gateway + "/chat/completions", "chat", mode: mode)
        }
        precondition(Stub.redirects == 2 && Stub.requests == count + 8)
        print("Click-only model listing, scoped credentials, metadata bounds and host isolation passed with URLProtocol.")
        print("Codex sign-in, isolated CLI, endpoint validation, request formats, redirect protection, cancellation and timeout passed with stubs.")
    }
}
