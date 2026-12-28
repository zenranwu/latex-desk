import Foundation
import Security
import CryptoKit

/// One instance per request. Neither route ever retries through the other provider.
final class CodexWriter {
    enum Provider { case codex, api, compatible(URL, String) }
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private static let cancelled = Failure("Writing request cancelled.")
    private static let timedOut = Failure("Writing request timed out. Check your connection and try again.")
    private static let noText = Failure("No complete text was returned. Try a shorter selection.")
    private static let cliFailed = Failure("Codex could not complete the request. Check your sign-in, usage limits and CLI version.")
    private static let signIn = Failure("Sign in to Codex with ChatGPT. API key logins cannot be used in this mode.")
    private static let keyFailure = Failure("Could not access the API key. Check the login keychain.")
    private static let responseLimit = 4 * 1024 * 1024
    private let lock = NSLock()
    private var stopped = false
    private let timeout: TimeInterval
    private let keySource: (Provider) throws -> String?
    private let transport: AnyClass?

    init() {
        timeout = 150
        keySource = Self.readKey
        transport = nil
    }

    #if CODEX_WRITER_PROBE
    init(timeout: TimeInterval, keySource: @escaping (Provider) throws -> String?, transport: AnyClass) {
        self.timeout = timeout
        self.keySource = keySource
        self.transport = transport
    }
    #endif

    private static let badAddress = Failure("Enter an HTTPS URL without credentials, a query or a fragment. HTTP is allowed only on localhost.")

    static func endpoint(_ value: String, format: String) throws -> URL {
        let suffix: String
        switch format {
        case "chat": suffix = "/chat/completions"
        case "responses": suffix = "/responses"
        case "messages": suffix = "/messages"
        default: throw Failure("Choose a supported API format.")
        }
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.contains("\\"), raw.rangeOfCharacter(from: .controlCharacters) == nil,
              var parts = URLComponents(string: raw), let host = parts.host?.lowercased(), !host.isEmpty,
              let scheme = parts.scheme?.lowercased(), parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host))
        else { throw badAddress }
        parts.scheme = scheme
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.isEmpty { parts.percentEncodedPath = "/v1" + suffix }
        else if path.hasSuffix("/v1") { parts.percentEncodedPath = path + suffix }
        guard let url = parts.url, let parsed = url.host?.lowercased(),
              parsed == host || "[" + parsed + "]" == host else { throw badAddress }
        return url
    }

    // A compatible server, even one configured with the official URL, never
    // inherits the OpenAI key. Separate paths on one API host can also differ.
    private static func keyQuery(for provider: Provider) throws -> [String: Any] {
        let account: String
        switch provider {
        case .codex: throw keyFailure
        case .api: account = "OpenAI API key"
        case .compatible(let address, let format):
            let url = try endpoint(address.absoluteString, format: format)
            account = "endpoint-" + SHA256.hash(data: Data(url.absoluteString.utf8)).map {
                String(format: "%02x", $0)
            }.joined()
        }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "local.latexdesk.app.openai",
                kSecAttrAccount as String: account,
                kSecAttrSynchronizable as String: false]
    }

    static func hasKey(for provider: Provider = .api) -> Bool {
        guard let query = try? keyQuery(for: provider) else { return false }
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private static func validatedKey(_ key: String) throws -> String {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 4096, value.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw Failure("Enter a valid API key without spaces or line breaks.") }
        return value
    }

    static func saveKey(_ key: String, for provider: Provider = .api) throws {
        let value = try validatedKey(key)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let query = try keyQuery(for: provider)
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw keyFailure }
    }

    /// Provisioning is create-only. A lookup followed by saveKey could
    /// replace an existing credential during a concurrent settings change.
    static func addKeyIfMissing(_ key: String, for provider: Provider) throws -> Bool {
        var item = try keyQuery(for: provider)
        item[kSecValueData as String] = Data(try validatedKey(key).utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { return false }
        guard status == errSecSuccess else { throw keyFailure }
        return true
    }

    static func deleteKey(for provider: Provider = .api) throws {
        let status = SecItemDelete(try keyQuery(for: provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keyFailure }
    }

    private static func readKey(_ provider: Provider) throws -> String? {
        var query = try keyQuery(for: provider)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { throw keyFailure }
        return value
    }

    func cancel() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func perform<Value>(_ work: @escaping () throws -> Value,
                                completion: @escaping (Result<Value, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Value, Error>
            do { result = .success(try work()) }
            catch let safe as Failure { result = .failure(safe) }
            catch { result = .failure(Failure("Could not start the writing request.")) }
            DispatchQueue.main.async {
                completion(self.isCancelled ? .failure(Self.cancelled) : result)
            }
        }
    }

    static func checkLogin(completion: @escaping (Result<String, Error>) -> Void) {
        let writer = CodexWriter()
        writer.perform({ try writer.localRequest(prompt: nil) }, completion: completion)
    }

    func generate(provider: Provider, model: String, instructions: String, input: String,
                  completion: @escaping (Result<String, Error>) -> Void) {
        perform({
            guard !self.isCancelled else { throw Self.cancelled }
            switch provider {
            case .codex:
                let prompt = """
                \(instructions)

                Follow the user's writing request below. If the input is JSON, "request" contains the
                instruction and "passage" is source text only. Do not use tools or access files.
                \(input)
                """
                return try self.localRequest(prompt: prompt)
            case .api, .compatible:
                return try self.apiRequest(provider: provider, model: model, instructions: instructions, input: input)
            }
        }, completion: completion)
    }

    // The app owns tool execution. All transports see the same JSON state,
    // including tools/results, never a provider-specific tool permission.
    func projectStep(provider: Provider, model: String, instructions: String, input: String,
                     completion: @escaping (Result<String, Error>) -> Void) {
        perform({
            guard !self.isCancelled else { throw Self.cancelled }
            switch provider {
            case .codex:
                return try self.localRequest(prompt: instructions + "\n\n" + input)
            case .api, .compatible:
                return try self.apiRequest(provider: provider, model: model,
                                           instructions: instructions, input: input)
            }
        }, completion: completion)
    }

    private static let execArguments: [String] = {
        var args = [
            "--no-daemon", "--ask-for-approval", "never", "exec", "--json", "--color", "never",
            "--sandbox", "read-only", "--ephemeral", "--skip-git-repo-check",
            "--ignore-user-config", "--ignore-rules", "--no-read-memories", "--no-subagents",
            "--web-search", "disabled", "-c", "forced_login_method=\"chatgpt\"",
            "-c", "mcp_servers={}", "-c", "history.persistence=\"none\"", "-c", "project_doc_max_bytes=0"
        ]
        for feature in ["shell_tool", "unified_exec", "hooks", "apps", "plugins", "browser_use",
                        "computer_use", "view_image", "image_generation", "shell_snapshot", "multi_agent_v2"] {
            args += ["--disable", feature]
        }
        return args + ["-"]
    }()

    private func localRequest(prompt: String?) throws -> String {
        guard let cli = try? CodexSetup.cli() else {
            throw Failure("Install ChatGPT with Codex or the Codex CLI, then sign in with ChatGPT.")
        }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        let status = try run(cli, in: directory, prompt: nil)
        let lines = String(decoding: status.data, as: UTF8.self).components(separatedBy: .newlines)
            .filter { $0.hasPrefix("Logged in") }
        guard status.ok, lines == ["Logged in using ChatGPT"] else { throw Self.signIn }
        guard let prompt else { return "Signed in with ChatGPT" }
        let output = try run(cli, in: directory, prompt: prompt)
        guard output.ok else { throw Self.cliFailed }
        var text: String?
        var done = false
        for line in output.data.split(separator: 10) {
            guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = event["type"] as? String else { throw Self.cliFailed }
            switch type {
            case "turn.started": done = false; text = nil
            case "item.completed":
                if let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message" {
                    text = item["text"] as? String
                }
            case "turn.completed": done = true
            case "error", "turn.failed": throw Self.cliFailed
            default: break
            }
        }
        guard done, let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Self.noText }
        return text
    }

    // Never put the prompt in argv, environment, logs, or a temporary output file.
    // Nonblocking I/O keeps cancellation and the deadline effective even for a hung CLI.
    private func run(_ executable: String, in directory: URL, prompt: String?) throws -> (ok: Bool, data: Data) {
        guard !isCancelled else { throw Self.cancelled }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = directory
        let inherited = ProcessInfo.processInfo.environment
        var env = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
                   "TMPDIR": NSTemporaryDirectory(), "LC_ALL": "C", "RUST_LOG": "off", "OTEL_SDK_DISABLED": "true"]
        if let path = inherited["CODEX_HOME"], path.hasPrefix("/") { env["CODEX_HOME"] = path }
        process.environment = env
        process.arguments = prompt == nil ? ["login", "status"] : Self.execArguments
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        // Login writes its status to stderr. Diagnostics from generation are discarded.
        if prompt == nil { process.standardError = output } else { process.standardError = FileHandle.nullDevice }
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        guard fcntl(writer.fileDescriptor, F_SETFL, O_NONBLOCK) == 0,
              fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0,
              fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else { throw Self.cliFailed }
        do { try process.run() } catch { throw Self.cliFailed }
        defer {
            if process.isRunning {
                let pid = process.processIdentifier
                kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
            }
            try? writer.close()
            try? reader.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + (prompt == nil ? min(timeout, 12) : timeout)
        var pending = Data((prompt ?? "").utf8)
        var closed = false, eof = false
        var response = Data(), buffer = [UInt8](repeating: 0, count: 16384)
        while ProcessInfo.processInfo.systemUptime < deadline {
            guard !isCancelled else { throw Self.cancelled }
            if !pending.isEmpty {
                let sent = pending.withUnsafeBytes { write(writer.fileDescriptor, $0.baseAddress, $0.count) }
                if sent > 0 { pending.removeFirst(sent) }
                else if sent < 0 && errno != EAGAIN && errno != EINTR { throw Self.cliFailed }
            }
            if pending.isEmpty && !closed { try? writer.close(); closed = true }
            if !eof {
                let n = read(reader.fileDescriptor, &buffer, buffer.count)
                if n > 0 {
                    guard response.count + n <= Self.responseLimit else { throw Self.cliFailed }
                    response.append(contentsOf: buffer.prefix(n))
                    continue
                }
                if n < 0 && errno != EAGAIN && errno != EINTR { throw Self.cliFailed }
                eof = n == 0
            }
            if eof && !process.isRunning { return (process.terminationStatus == 0 && pending.isEmpty, response) }
            usleep(15_000)
        }
        throw Self.timedOut
    }

    // Only standard /v1 routes have a predictable models endpoint. Preserve
    // any gateway prefix, scheme, host and port. Never guess at a custom path.
    static func modelsURL(for provider: Provider) -> URL? {
        guard case .compatible(let address, let format) = provider,
              address.scheme == "https", (try? endpoint(address.absoluteString, format: format)) == address,
              var route = URLComponents(url: address, resolvingAgainstBaseURL: false) else { return nil }
        let suffix = format == "chat" ? "/chat/completions" : "/" + format
        let path = route.percentEncodedPath
        guard path.hasSuffix("/v1" + suffix), !path.contains("%"), !path.contains("//"),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        route.percentEncodedPath = String(path.dropLast(suffix.count)) + "/models"
        return route.url
    }

    func listModels(for provider: Provider, completion: @escaping (Result<[String], Error>) -> Void) {
        perform({
            guard !self.isCancelled, let url = Self.modelsURL(for: provider),
                  case .compatible(_, let format) = provider else { throw Self.badAddress }
            // Look up the saved writing endpoint, never the derived listing URL.
            let key = try self.keySource(provider).map(Self.validatedKey)
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if format == "messages" {
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                if let key { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            } else if let key {
                request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            }
            let data = try self.send(request, timeout: min(self.timeout, 10), limit: 256 * 1024)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
                  json["error"] == nil || json["error"] is NSNull,
                  let rows = json["data"] as? [[String:Any]] else { throw Self.noText }
            var names = Set<String>()
            for item in rows.prefix(2000) {
                guard let id = item["id"] as? String, (1...128).contains(id.utf8.count),
                      id.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.:/+-]*\z"#, options: .regularExpression) != nil,
                      !id.contains(".."), !id.contains("//"), key.map({ !id.contains($0) }) ?? true else { continue }
                names.insert(id)
                if names.count == 256 { break }
            }
            guard !names.isEmpty else { throw Self.noText }
            return names.sorted()
        }, completion: completion)
    }

    private func send(_ request: URLRequest, timeout: TimeInterval, limit: Int) throws -> Data {
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForResource = timeout
        settings.timeoutIntervalForRequest = timeout
        if let transport { settings.protocolClasses = [transport] }
        let reply = Reply(limit: limit)
        let session = URLSession(configuration: settings, delegate: reply, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard !isCancelled else { throw Self.cancelled }
        let task = session.dataTask(with: request)
        task.resume()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while reply.finished.wait(timeout: .now() + 0.05) != .success {
            guard !isCancelled else { throw Self.cancelled }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw Self.timedOut }
        }
        guard let response = task.response as? HTTPURLResponse, response.url == request.url,
              !reply.failed, response.statusCode == 200 else {
            if (task.error as? URLError)?.code == .timedOut { throw Self.timedOut }
            switch (task.response as? HTTPURLResponse)?.statusCode {
            case 401, 403: throw Failure("The API denied access. Check your API key and model permissions.")
            case 429: throw Failure("The API usage or rate limit was reached.")
            default: throw Failure("API request failed. Check your model and connection.")
            }
        }
        return reply.data
    }

    private func apiRequest(provider: Provider, model: String, instructions: String, input: String) throws -> String {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256, name.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw Failure("Enter a model name.") }
        let url: URL, format: String, official: Bool
        switch provider {
        case .codex: throw Self.cliFailed
        case .api:
            url = URL(string: "https://api.openai.com/v1/responses")!
            format = "responses"
            official = true
        case .compatible(let address, let type):
            url = try Self.endpoint(address.absoluteString, format: type)
            format = type
            official = false
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let secret = try keySource(provider) {
            let key = try Self.validatedKey(secret)
            if format == "messages" { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            else { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        } else if official || url.host?.lowercased() == "api.openai.com" {
            throw Failure("Save an OpenAI API key in Settings first.")
        } else if url.host?.lowercased() == "api.deepseek.com" {
            throw Failure("Save your DeepSeek API key in AI Writing settings first.")
        }
        if format == "messages" {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": name, "system": instructions, "max_tokens": 4096,
                "messages": [["role": "user", "content": input]]
            ])
        } else if format == "chat" {
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": name, "messages": [
                    ["role": "system", "content": instructions],
                    ["role": "user", "content": input]
                ]
            ])
        } else {
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": name, "instructions": instructions, "input": input, "store": false,
                "tools": [], "tool_choice": "none"
            ])
        }
        let data = try send(request, timeout: timeout, limit: Self.responseLimit)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["error"] == nil || object["error"] is NSNull else { throw Self.noText }
        if format == "messages" {
            guard object["type"] as? String == "message", object["role"] as? String == "assistant",
                  object["stop_reason"] as? String == "end_turn",
                  let parts = object["content"] as? [[String: Any]] else { throw Self.noText }
            let text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Self.noText }
            return text
        }
        if format == "chat" {
            guard let choice = (object["choices"] as? [[String: Any]])?.first,
                  choice["finish_reason"] == nil || choice["finish_reason"] as? String == "stop",
                  let message = choice["message"] as? [String: Any],
                  message["role"] == nil || message["role"] as? String == "assistant",
                  message["refusal"] == nil || message["refusal"] is NSNull,
                  let text = message["content"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Self.noText }
            return text
        }
        func completed(_ item: [String: Any]) -> Bool {
            item["status"] as? String == "completed" || (!official && item["status"] == nil)
        }
        guard completed(object), let output = object["output"] as? [[String: Any]] else { throw Self.noText }
        var text = ""
        for item in output {
            if item["type"] as? String == "reasoning" { continue }
            guard item["type"] as? String == "message", item["role"] as? String == "assistant",
                  completed(item), let parts = item["content"] as? [[String: Any]]
            else { throw Self.noText }
            for part in parts {
                guard part["type"] as? String == "output_text", let value = part["text"] as? String
                else { throw Self.noText }
                text += value
            }
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Self.noText }
        return text
    }

    // URLSession serializes delegate callbacks. The worker reads the response
    // only after completion, and no redirect can forward the authorization header.
    private final class Reply: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let finished = DispatchSemaphore(value: 0)
        let limit: Int
        init(limit: Int) { self.limit = limit }
        var data = Data()
        var failed = false

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard self.data.count + data.count <= limit else {
                failed = true
                dataTask.cancel()
                return
            }
            self.data.append(data)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if error != nil { failed = true }
            finished.signal()
        }
    }
}
