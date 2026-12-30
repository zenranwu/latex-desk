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
    static var effort: String?
    static var multiAgent = false
    static var writingTimeout: TimeInterval?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests += 1
        let url = request.url!
        precondition(url == Self.expected, "Unexpected endpoint or redirect")
        precondition(request.value(forHTTPHeaderField: "OpenAI-Beta") == (Self.multiAgent ? "responses_multi_agent=v1" : nil))
        if url.path.hasSuffix("/v1/models") {
            precondition(request.httpMethod == "GET" && request.httpBody == nil && request.httpBodyStream == nil)
            precondition(request.timeoutInterval > 0 && request.timeoutInterval <= 10)
            precondition(request.value(forHTTPHeaderField: "Authorization") == Self.authorization)
            precondition(request.value(forHTTPHeaderField: "Accept") == "application/json")
            if Self.format == "messages" {
                precondition(request.value(forHTTPHeaderField: "x-api-key") == "key-compatible")
                precondition(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            } else {
                precondition(request.value(forHTTPHeaderField: "x-api-key") == nil)
                precondition(request.value(forHTTPHeaderField: "anthropic-version") == nil)
            }
            reply(url)
            return
        }
        precondition(request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Accept") == "application/json")
        if let timeout = Self.writingTimeout {
            precondition(request.timeoutInterval == timeout)
        } else {
            precondition(request.timeoutInterval.isFinite && request.timeoutInterval > 365 * 24 * 3600)
        }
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
        precondition(body["model"] as? String == (Self.multiAgent ? "gpt-6.3-astra" : "demo"))
        if !Self.multiAgent { precondition(body["multi_agent"] == nil) }
        if let effort = Self.effort, Self.format == "responses" {
            precondition(body["reasoning"] as? [String: String] == ["effort":effort])
        } else {
            precondition(body["reasoning"] == nil)
        }
        if let effort = Self.effort, Self.format == "chat" {
            precondition(body["reasoning_effort"] as? String == effort)
        } else {
            precondition(body["reasoning_effort"] == nil)
        }
        if let effort = Self.effort, Self.format == "messages" {
            precondition(body["output_config"] as? [String:String] == ["effort":effort])
        } else {
            precondition(body["output_config"] == nil)
        }
        precondition(body["thinking"] == nil)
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
        } else if Self.multiAgent {
            let configuration = body["multi_agent"] as! [String:Any]
            precondition(configuration["enabled"] as? Bool == true && configuration["max_concurrent_subagents"] as? Int == 3)
            precondition(body["store"] as? Bool == false && body["tool_choice"] == nil)
            precondition((body["tools"] as? [Any])?.isEmpty == true)
            precondition(body["input"] as? String == "sensitive")
        } else {
            precondition(body["store"] as? Bool == false && body["tool_choice"] as? String == "none")
            precondition((body["tools"] as? [Any])?.isEmpty == true)
            precondition(body["input"] as? String == "sensitive" && body["instructions"] as? String == "rewrite")
        }
        reply(url)
    }
    private func reply(_ url: URL) {
        if Self.mode == "hang" { return }
        let failures: [String: URLError.Code] = ["lost": .networkConnectionLost, "offline": .notConnectedToInternet,
                                                 "timedOut": .timedOut, "tls": .serverCertificateUntrusted]
        if let code = failures[Self.mode] {
            client?.urlProtocol(self, didFailWithError: URLError(code, userInfo: [NSLocalizedDescriptionKey:"sensitive"]))
            return
        }
        if Self.mode == "redirect" {
            let target = URL(string: "https://elsewhere.invalid/redirect")!
            let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: ["Location":target.absoluteString])!
            Self.redirects += 1
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            return
        }
        let codes = ["invalid_api_key":401, "insufficient_permissions":403, "model_not_found":404,
                     "insufficient_quota":429, "rate_limit_exceeded":429, "unknown":400]
        let code = codes[Self.mode] ?? Int(Self.mode) ?? 200
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let payload: String
        switch Self.mode {
        case "models":
            payload = #"{"data":[{"id":"translator-1"},{"id":"lab/demo:v2"},{"id":"translator-1"},{"id":"bad name"},{"id":"bad\n"},{"id":"../invalid"},{"id":"key-compatible"},{"id":"<private>"},{"not":"an id"}]}"#
        case "official":
            let echoed = String(Self.authorization!.dropFirst(7))
            payload = #"{"data":[{"id":"gpt-5-mini"},{"id":"gpt-4.1"},{"id":"gpt-5-mini"},{"id":"\#(echoed)"},{"id":"model-\#(echoed.uppercased())"},{"id":"sk-proj-redacted"},{"id":"nested/sk-other"},{"id":"hf_example"},{"id":"bad\nname"},{"id":"https://host.invalid/"},{"id":"<private>"},{"id":"../invalid"}]}"#
        case "embedded":
            payload = #"{"error":{"type":"insufficient_quota","message":"sensitive"}}"#
        case "invalid_api_key", "insufficient_permissions", "model_not_found", "insufficient_quota", "rate_limit_exceeded":
            payload = #"{"error":{"code":"\#(Self.mode)","message":"sensitive key-official"}}"#
        case "unknown":
            payload = #"{"error":{"code":"sensitive","type":"sensitive","message":"sensitive"}}"#
        case "oversize": payload = #"{"data":[{"id":"demo"}],"extra":""# + String(repeating: "x", count: 300000) + #""}"#
        case "malformed": payload = "sensitive"
        case "empty": payload = " \n "
        case "html": payload = "<html>sensitive</html>"
        case "stream": payload = "data: sensitive\n\n"
        case "incompleteJSON": payload = "{\"sensitive\":"
        case "phases": payload = #"{"status":"completed","output":[{"type":"message","phase":"commentary","role":"assistant","status":"completed","content":[{"type":"output_text","text":"sensitive"}]},{"type":"message","phase":"final_answer","role":"assistant","status":"completed","content":[{"type":"output_text","text":"final"}]}]}"#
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
        func awaitResult(_ expected: String?, failure: String? = nil, resumable: Bool = false,
                         launch: (@escaping (Result<String, Error>) -> Void) -> Void) {
            var received = false
            launch { result in
                precondition(Thread.isMainThread && !received)
                received = true
                switch result {
                case .success(let text): precondition(text == expected, "Unexpected text")
                case .failure(let error):
                    precondition(expected == nil, error.localizedDescription)
                    precondition(CodexWriter.canResume(error) == resumable, "Wrong resume policy for \(Stub.mode)")
                    let message = error.localizedDescription
                    precondition(!message.contains("sensitive") && !message.contains("key-official"))
                    if let failure { precondition(message.contains(failure), "Unexpected diagnostic for \(Stub.mode): \(message)") }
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
        func request(_ provider: Provider, _ expected: String?, timeout: TimeInterval? = nil,
                     cancel: Bool = false, input: String = "sensitive", missing: Bool = false, project: Bool = false,
                     failure: String? = nil, resumable: Bool = false, effort: String? = nil,
                     multiAgent: Bool = false, model: String = "demo") {
            Stub.writingTimeout = timeout
            Stub.multiAgent = multiAgent
            Stub.effort = effort
            let writer = CodexWriter(timeout: timeout, keySource: { route in
                if missing { return nil }
                switch route {
                case .codex: fatalError("CLI path read a key")
                case .api: return "key-official"
                case .compatible: return "key-compatible"
                }
            }, transport: Stub.self)
            var phases = [String]()
            writer.onProgress = { phase in
                precondition(Thread.isMainThread && !phase.contains("sensitive"))
                phases.append(phase)
            }
            awaitResult(expected, failure: failure, resumable: resumable) { completion in
                if project {
                    writer.projectStep(provider: provider, model: model, instructions: "rewrite", input: input,
                                       reasoningEffort: effort, multiAgent: multiAgent, completion: completion)
                } else {
                    writer.generate(provider: provider, model: model, instructions: "rewrite", input: input,
                                    reasoningEffort: effort, completion: completion)
                }
                if cancel { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { writer.cancel() } }
            }
            if expected != nil, case .api = provider {
                precondition(phases.first == "Connecting…" && phases.last == "Receiving reply…")
            }
        }
        try mode("badlogin")
        awaitResult(nil, launch: CodexWriter.checkLogin)
        request(.codex, nil)
        precondition(!fm.fileExists(atPath: started))
        try mode("ok")
        awaitResult("Signed in with ChatGPT", launch: CodexWriter.checkLogin)
        request(.codex, "final answer")
        request(.codex, "final answer", project: true, effort: "high")
        let cwd = try String(contentsOfFile: started, encoding: .utf8).trimmingCharacters(in: .newlines)
        precondition(!cwd.isEmpty && !fm.fileExists(atPath: cwd))
        for value in ["incomplete", "failure", "early"] {
            try mode(value)
            request(.codex, nil, input: String(repeating: "sensitive", count: value == "early" ? 80000 : 1),
                    failure: "complete reply", resumable: true)
        }
        try mode("hang")
        request(.codex, nil, timeout: 0.35, input: String(repeating: "sensitive", count: 80000), resumable: true)
        request(.codex, nil, cancel: true, failure: "cancelled")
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
        request(.api, nil, failure: "reasoning effort", effort: "sensitive")
        request(.api, nil, project: true, failure: "requires GPT", multiAgent: true)
        request(.codex, nil, project: true, failure: "requires GPT", multiAgent: true, model: "gpt-6.3-astra")
        request(.compatible(Stub.expected, "responses"), nil, project: true, failure: "requires GPT",
                multiAgent: true, model: "gpt-6.3-astra")
        request(.compatible(URL(string: "https://api.deepseek.com/chat/completions")!, "chat"), nil, missing: true)
        precondition(Stub.requests == 0)
        // An ordinary answer without explicit root attribution must never
        // be interpreted as an edit when delegation is enabled.
        request(.api, nil, project: true, failure: "single final answer", effort: "max",
                multiAgent: true, model: "gpt-6.3-astra")
        request(.api, "api answer")
        request(.api, "api answer", project: true)
        for level in ["none", "minimal", "low", "medium", "high", "xhigh", "max"] {
            request(.api, "api answer", effort: level)
            request(.api, "api answer", project: true, effort: level)
        }
        for mode in ["401", "429", "500", "truncated", "redirect"] {
            Stub.mode = mode
            request(.api, nil)
        }
        for (mode, text) in [("malformed","invalid JSON"), ("incompleteJSON","invalid JSON"),
                             ("empty","empty reply"), ("html","web page"), ("stream","event stream")] {
            let before = Stub.requests
            Stub.mode = mode
            request(.api, nil, project: true, failure: text, resumable: true)
            precondition(Stub.requests == before + 1, "Do not automatically replay a paid request")
        }
        Stub.mode = "phases"
        request(.api, "final", project: true)
        for (mode, diagnostic) in [("invalid_api_key", "rejected this key"), ("insufficient_permissions", "Access denied"),
                                   ("model_not_found", "model ID"), ("insufficient_quota", "quota"), ("embedded", "quota"),
                                   ("rate_limit_exceeded", "rate limit"), ("unknown", "request failed")] {
            Stub.mode = mode
            request(.api, nil, failure: diagnostic, resumable: mode == "rate_limit_exceeded")
        }
        let beforeFailures = Stub.requests
        for mode in ["lost", "offline", "timedOut", "408", "502", "503", "504"] {
            Stub.mode = mode
            request(.api, nil, project: true, resumable: true)
        }
        precondition(Stub.requests == beforeFailures + 7, "Unexpected automatic retry")
        Stub.mode = "tls"
        request(.api, nil)
        precondition(Stub.redirects == 1)
        Stub.mode = "hang"
        request(.api, nil, timeout: 0.25, failure: "timed out", resumable: true)
        request(.api, nil, cancel: true, project: true, failure: "cancelled")
        Stub.mode = "ok"
        Stub.authorization = "Bearer key-compatible"
        // Even a custom route pointing to the official host has its own key.
        request(.compatible(Stub.expected, "responses"), "api answer")
        for format in ["chat", "responses", "messages"] {
            let levels = WritingModelOptions.customEfforts("vendor/demo", format: format, host: "api.example.invalid")
            precondition(levels == ["low", "medium", "high", "xhigh", "max"])
        }
        precondition(WritingModelOptions.customEfforts("vendor/gpt-5", format: "chat", host: nil) == ["minimal", "low", "medium", "high"])
        precondition(WritingModelOptions.customEfforts("vendor/claude-opus-4-6", format: "messages", host: nil) == ["low", "medium", "high", "max"])
        precondition(WritingModelOptions.customEfforts("deepseek-flash", format: "chat", host: nil) == ["low", "high", "max"])
        precondition(WritingModelOptions.customEfforts("alias", format: "responses", host: "api.deepseek.com") == ["none", "low", "high", "max"])
        Stub.expected = try CodexWriter.endpoint("https://api.example.invalid/v1", format: "responses")
        request(.compatible(Stub.expected, "responses"), "api answer")
        request(.compatible(Stub.expected, "responses"), "api answer", effort: "max")
        request(.compatible(Stub.expected, "responses"), "api answer", project: true, effort: "high")
        Stub.expected = try CodexWriter.endpoint("https://api.example.invalid/v1", format: "chat")
        Stub.format = "chat"
        let customEndpoint = Stub.expected
        Stub.expected = URL(string: "https://api.deepseek.com/chat/completions")!
        request(.compatible(Stub.expected, "chat"), "chat answer")
        request(.compatible(Stub.expected, "chat"), "chat answer", project: true, effort: "max")
        let preInvalid = Stub.requests
        request(.compatible(Stub.expected, "chat"), nil, failure: "Default", effort: "xhigh")
        precondition(Stub.requests == preInvalid)
        Stub.expected = customEndpoint
        Stub.mode = "html"
        request(.compatible(Stub.expected, "chat"), nil, project: true, failure: "web page", resumable: true)
        Stub.mode = "ok"
        request(.compatible(Stub.expected, "chat"), "chat answer")
        request(.compatible(Stub.expected, "chat"), "chat answer", effort: "medium")
        request(.compatible(Stub.expected, "chat"), "chat answer", project: true, effort: "xhigh")
        let preRejection = Stub.requests
        for rejected in ["unknown", "422"] {
            Stub.mode = rejected
            request(.compatible(Stub.expected, "chat"), nil, failure: "choose Default", effort: "high")
        }
        precondition(Stub.requests == preRejection + 2, "No fallback request on unsupported effort")
        Stub.mode = "ok"
        Stub.authorization = nil
        request(.compatible(Stub.expected, "chat"), "chat answer", missing: true)
        Stub.mode = "short"
        request(.compatible(Stub.expected, "chat"), nil, missing: true)
        Stub.mode = "ok"
        Stub.format = "messages"
        Stub.expected = try CodexWriter.endpoint("https://api.example.invalid/v1", format: "messages")
        precondition(Stub.expected.absoluteString == "https://api.example.invalid/v1/messages")
        request(.compatible(Stub.expected, "messages"), "messages answer")
        request(.compatible(Stub.expected, "messages"), "messages answer", effort: "medium")
        request(.compatible(Stub.expected, "messages"), "messages answer", project: true, effort: "low")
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
        Stub.format = "responses"
        Stub.expected = URL(string: "https://api.openai.com/v1/models")
        precondition(CodexWriter.modelsURL(for: .api) == Stub.expected && CodexWriter.modelsURL(for: .codex) == nil)
        func official(_ mode: String, key: String? = nil, saved: String? = "key-official",
                      provider: Provider = .api, failure: String? = nil) {
            Stub.mode = mode
            Stub.authorization = (key ?? saved).map { "Bearer " + $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let writer = CodexWriter(keySource: { route in
                guard key == nil, case .api = route else { fatalError("Unexpected credential lookup") }
                return saved
            }, transport: Stub.self)
            awaitResult(failure == nil ? "gpt-5-mini,gpt-4.1" : nil, failure: failure) { completion in
                writer.listModels(for: provider, openAIKey: key) { result in
                    completion(result.map { $0.joined(separator: ",") })
                }
            }
        }
        let before = Stub.requests
        official("official", saved: nil, failure: "Enter an OpenAI API key")
        for key in ["", "  \n", "bad key", "bad\nkey"] {
            official("official", key: key, failure: "valid API key")
        }
        official("official", key: "pending", provider: .compatible(URL(string: gateway + "/responses")!, "responses"), failure: "HTTPS")
        official("official", key: "pending", provider: .codex, failure: "HTTPS")
        precondition(Stub.requests == before)
        official("official")
        official("official", key: "  pending-key\n")
        official("invalid_api_key", key: "pending-key", failure: "rejected this key")
        official("403", failure: "Model list access denied")
        official("redirect", key: "pending-key", failure: "request failed")
        precondition(Stub.redirects == 3 && Stub.requests == before + 5)
        print("Opt-in effort for official and all custom formats, omission at Default, rejection, cancellation and manual resume passed.")
        print("Official model discovery, unsaved-key isolation and sanitized API diagnostics passed with URLProtocol.")
        print("Click-only model listing, scoped credentials, metadata bounds and host isolation passed with URLProtocol.")
        print("Codex sign-in, isolated CLI, endpoint validation, request formats, redirect protection, cancellation and timeout passed with stubs.")
    }
}
