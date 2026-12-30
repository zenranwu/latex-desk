import Foundation
import Security
import CryptoKit

/// One instance per request. Neither route ever retries through the other provider.
final class CodexWriter {
    enum Provider { case codex, api, compatible(URL, String) }
    private static let reasoningEfforts = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
    private struct Failure: LocalizedError {
        let errorDescription: String?
        let rejectedKey: Bool
        let resumable: Bool
        init(_ message: String, rejectedKey: Bool = false, resumable: Bool = false) {
            errorDescription = message
            self.rejectedKey = rejectedKey
            self.resumable = resumable
        }
    }
    static func rejectedKey(_ error: Error) -> Bool { (error as? Failure)?.rejectedKey == true }
    // The provider may already have processed a lost request. Only the user
    // can decide to try the current step again.
    static func canResume(_ error: Error) -> Bool { (error as? Failure)?.resumable == true }
    private static let cancelled = Failure("Writing request cancelled.")
    private static let timedOut = Failure("The request timed out before a complete response arrived.", resumable: true)
    private static let disconnected = Failure("The API connection was interrupted. Check your connection.", resumable: true)
    private static let noText = Failure("No complete text was returned. Try a shorter selection.")
    private static let cliFailed = Failure("Codex could not complete the request. Check your sign-in, usage limits and CLI version.")
    private static let cliInterrupted = Failure("Codex ended before returning a complete reply.", resumable: true)
    private static let signIn = Failure("Sign in to Codex with ChatGPT. API key logins cannot be used in this mode.")
    private static let keyFailure = Failure("Could not access the API key. Check the login keychain.")
    private static let responseLimit = 4 * 1024 * 1024
    private let lock = NSLock()
    private var stopped = false
    // Writing has no application deadline. Only tests can inject a short one.
    private let timeout: TimeInterval?
    private let keySource: (Provider) throws -> String?
    private let transport: AnyClass?
    // Only fixed, local phase descriptions cross into the UI. Never forward
    // headers, provider diagnostics, or an unvalidated partial response.
    var onProgress: ((String) -> Void)?
    private func progress(_ phase: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isCancelled else { return }
            self.onProgress?(phase)
        }
    }

    init() {
        timeout = nil
        keySource = Self.readKey
        transport = nil
    }

    #if CODEX_WRITER_PROBE
    init(timeout: TimeInterval? = nil, keySource: @escaping (Provider) throws -> String?, transport: AnyClass) {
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
                  reasoningEffort: String? = nil,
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
                return try self.apiRequest(provider: provider, model: model, instructions: instructions,
                                           input: input, reasoningEffort: reasoningEffort)
            }
        }, completion: completion)
    }

    static func supportsMultiAgent(_ provider: Provider, model: String) -> Bool {
        guard case .api = provider else { return false }
        return model.range(of: #"^gpt-6\.3-astra(?:-\d{4}-\d{2}-\d{2})?$"#, options: .regularExpression) != nil
    }

    // The app owns tool execution. All transports see the same JSON state,
    // including tools/results, never a provider-specific tool permission.
    func projectStep(provider: Provider, model: String, instructions: String, input: String,
                     reasoningEffort: String? = nil, multiAgent: Bool = false,
                     completion: @escaping (Result<String, Error>) -> Void) {
        perform({
            guard !self.isCancelled else { throw Self.cancelled }
            if multiAgent && !Self.supportsMultiAgent(provider, model: model) {
                throw Failure("Multi-agent requires GPT-6.3 Astra on the OpenAI API.")
            }
            switch provider {
            case .codex:
                return try self.localRequest(prompt: instructions + "\n\n" + input)
            case .api, .compatible:
                return try self.apiRequest(provider: provider, model: model,
                                           instructions: instructions, input: input, reasoningEffort: reasoningEffort,
                                           multiAgent: multiAgent)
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
        if prompt != nil { progress("Running Codex…") }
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
        guard output.ok else { throw Self.cliInterrupted }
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
            case "error", "turn.failed": throw Self.cliInterrupted
            default: break
            }
        }
        guard done else { throw Self.cliInterrupted }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Self.noText }
        return text
    }

    // Never put the prompt in argv, environment, logs, or a temporary output file.
    // Nonblocking I/O keeps cancellation effective even for a hung CLI.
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
        let duration = prompt == nil ? min(timeout ?? 12, 12) : timeout
        let deadline = duration.map { ProcessInfo.processInfo.systemUptime + $0 }
        var pending = Data((prompt ?? "").utf8)
        var closed = false, eof = false
        var response = Data(), buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            guard !isCancelled else { throw Self.cancelled }
            if let deadline, ProcessInfo.processInfo.systemUptime >= deadline { throw Self.timedOut }
            if !pending.isEmpty {
                let sent = pending.withUnsafeBytes { write(writer.fileDescriptor, $0.baseAddress, $0.count) }
                if sent > 0 { pending.removeFirst(sent) }
                else if sent < 0 && errno == EPIPE { throw Self.cliInterrupted }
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
    }

    // Only standard /v1 routes have a predictable models endpoint. Preserve
    // any gateway prefix, scheme, host and port. Never guess at a custom path.
    static func modelsURL(for provider: Provider) -> URL? {
        if case .api = provider { return URL(string: "https://api.openai.com/v1/models") }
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

    func listModels(for provider: Provider, openAIKey: String? = nil,
                    completion: @escaping (Result<[String], Error>) -> Void) {
        perform({
            guard !self.isCancelled else { throw Self.cancelled }
            guard let url = Self.modelsURL(for: provider) else { throw Self.badAddress }
            let key: String?, official: Bool
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            switch provider {
            case .api:
                // An explicit replacement belongs only to this request. Never
                // save it or fall back to the old key if validation fails.
                official = true
                guard let value = try openAIKey ?? self.keySource(.api) else {
                    throw Failure("Enter an OpenAI API key to list models.")
                }
                let secret = try Self.validatedKey(value)
                key = secret
                request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
            case .compatible(_, let format):
                guard openAIKey == nil else { throw Self.badAddress }
                official = false
                // Look up the saved writing endpoint, never the derived listing URL.
                key = try self.keySource(provider).map(Self.validatedKey)
                if format == "messages" {
                    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                    if let key { request.setValue(key, forHTTPHeaderField: "x-api-key") }
                } else if let key {
                    request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
                }
            case .codex: throw Self.badAddress
            }
            let json = try self.send(request, timeout: min(self.timeout ?? 10, 10), limit: official ? 2 * 1024 * 1024 : 256 * 1024)
            let unavailable = Failure("No usable model IDs were returned. Enter a model name manually.")
            guard let rows = json["data"] as? [[String:Any]] else { throw unavailable }
            var seen = Set<String>(), names = [String]()
            for item in rows.prefix(official ? 10000 : 2000) {
                guard let id = item["id"] as? String, (1...128).contains(id.utf8.count),
                      id.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.:/+-]*\z"#, options: .regularExpression) != nil,
                      !id.contains(".."), !id.contains("//"),
                      id.range(of: #"(?i)(?:^|[.:/+_-])(?:sk|pk|rk|hf|bearer|api[-_]?key|secret|token)[-_]"#,
                               options: .regularExpression) == nil,
                      key.map({ !id.localizedCaseInsensitiveContains($0) }) ?? true,
                      seen.insert(id).inserted else { continue }
                names.append(id)
                if names.count == (official ? 2000 : 256) { break }
            }
            guard !names.isEmpty else { throw unavailable }
            return official ? names : names.sorted()
        }, completion: completion)
    }

    private func send(_ request: URLRequest, timeout: TimeInterval?, limit: Int,
                      effortSelected: Bool = false) throws -> [String: Any] {
        // URLSession has its own idle and resource defaults. Use a finite
        // 50-year horizon that fits both Int32 seconds and Int64 nanoseconds.
        // The OS, network or service can still end a pending request.
        let interval = timeout ?? (50 * 365 * 24 * 60 * 60)
        var request = request
        request.timeoutInterval = interval
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForResource = interval
        settings.timeoutIntervalForRequest = interval
        if let transport { settings.protocolClasses = [transport] }
        let reply = Reply(limit: limit) { [weak self] in self?.progress($0) }
        let session = URLSession(configuration: settings, delegate: reply, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard !isCancelled else { throw Self.cancelled }
        let task = session.dataTask(with: request)
        progress("Connecting…")
        task.resume()
        let deadline = timeout.map { ProcessInfo.processInfo.systemUptime + $0 }
        while reply.finished.wait(timeout: .now() + 0.05) != .success {
            guard !isCancelled else { throw Self.cancelled }
            if let deadline, ProcessInfo.processInfo.systemUptime >= deadline { throw Self.timedOut }
        }
        if reply.oversized { throw Failure("The API response was too large to process. Try a narrower request.") }
        guard let response = task.response as? HTTPURLResponse, response.url == request.url, !reply.failed else {
            switch (task.error as? URLError)?.code {
            case .timedOut: throw Self.timedOut
            case .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost,
                 .dnsLookupFailed, .cannotFindHost: throw Self.disconnected
            default: throw Failure("API request failed. Check your connection.")
            }
        }
        let object = try? JSONSerialization.jsonObject(with: reply.data) as? [String: Any]
        let error = object?["error"]
        if response.statusCode != 200 || (error != nil && !(error is NSNull)) {
            if request.value(forHTTPHeaderField: "OpenAI-Beta") != nil,
               [400, 403, 422].contains(response.statusCode),
               let parameter = (error as? [String: Any])?["param"] as? String,
               parameter == "multi_agent" || parameter.hasPrefix("multi_agent.") {
                throw Failure("The API rejected Multi-agent. Check beta access or turn it off and try again.")
            }
            throw Self.apiFailure(response.statusCode, error: error as? [String: Any],
                                  listing: request.httpMethod == "GET", effortSelected: effortSelected)
        }
        guard let object else {
            // Some gateways use 200 even for an empty body or a login page.
            // Keep the checkpoint, but do not blindly replay a billable POST.
            let reason: String
            let start = String(decoding: reply.data.prefix(512), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if reply.data.allSatisfy({ [9,10,13,32].contains($0) }) {
                reason = "The API returned an empty reply (HTTP 200)."
            } else if response.mimeType == "text/html" || start.hasPrefix("<") {
                reason = "A web page arrived instead of API data (HTTP 200). Check the API address and network proxy."
            } else if response.mimeType == "text/event-stream" || start.hasPrefix("data:") || start.hasPrefix("event:") {
                reason = "The API sent an unexpected event stream. Check that the endpoint supports non-streaming JSON."
            } else {
                reason = "The API reply was incomplete or invalid JSON (HTTP 200)."
            }
            throw Failure(reason, resumable: request.httpMethod == "POST")
        }
        return object
    }

    // Provider messages can contain credentials and manuscript excerpts. Only
    // recognized error codes may select one of these fixed local messages.
    private static func apiFailure(_ status: Int, error: [String: Any]?, listing: Bool, effortSelected: Bool) -> Failure {
        let denied = Failure(listing ? "Model list access denied. Check permissions or enter a model manually."
                                     : "Access denied. Check the API key’s writing and model permissions.")
        let invalid = Failure("The API rejected this key. Check that you copied the full, active key.", rejectedKey: true)
        for case let code as String in [error?["code"], error?["type"]] {
            switch code {
            case "invalid_api_key", "authentication_error": return invalid
            case "insufficient_permissions", "permission_denied", "permission_error": return denied
            case "model_not_found": return Failure("Model unavailable. Check the exact model ID and your project’s access.")
            case "insufficient_quota", "billing_hard_limit_reached", "billing_not_active",
                 "credit_balance_exhausted", "project_spend_limit_exceeded", "organization_spend_limit_exceeded",
                 "api_key_spend_limit_exceeded", "organization_usage_limit_exceeded":
                return Failure("API quota unavailable. Check your API billing and usage limits.")
            case "rate_limit_exceeded", "rate_limit_error":
                return Failure("API rate limit reached. Please wait and try again.", resumable: true)
            case "unsupported_country_region_territory": return Failure("This API is unavailable in your region.")
            default: continue
            }
        }
        if effortSelected && [200, 400, 422].contains(status) {
            return Failure("The API rejected this request. If this model does not support the selected reasoning effort, choose Default and try again.")
        }
        switch status {
        case 401: return invalid
        case 403: return denied
        case 408, 504: return timedOut
        case 429: return Failure("The API usage or rate limit was reached.")
        case 502, 503: return Failure("The API service is temporarily unavailable.", resumable: true)
        case 500...599: return Failure("The API service is unavailable. Try again later.")
        default: return Failure("API request failed. Check your model and connection.")
        }
    }

    private func apiRequest(provider: Provider, model: String, instructions: String, input: String,
                            reasoningEffort: String?, multiAgent: Bool = false) throws -> String {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256, name.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw Failure("Enter a model name.") }
        let url: URL, format: String, official: Bool
        switch provider {
        case .codex: throw Self.cliFailed
        case .api:
            if let reasoningEffort, !Self.reasoningEfforts.contains(reasoningEffort) {
                throw Failure("Choose a supported reasoning effort.")
            }
            url = URL(string: "https://api.openai.com/v1/responses")!
            format = "responses"
            official = true
        case .compatible(let address, let type):
            url = try Self.endpoint(address.absoluteString, format: type)
            format = type
            official = false
            if let reasoningEffort,
               !WritingModelOptions.customEfforts(name, format: format, host: url.host).contains(reasoningEffort) {
                throw Failure("Choose a supported reasoning effort or return to Default.")
            }
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let secret = try keySource(provider) {
            let key = try Self.validatedKey(secret)
            if format == "messages" { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            else { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        } else if official || url.host?.lowercased() == "api.openai.com" {
            throw Failure("Save an OpenAI API key in Settings first.")
        } else if url.host?.lowercased() == "api.deepseek.com" {
            throw Failure("Save your DeepSeek API key in AI Writing settings first.")
        }
        var body: [String: Any]
        if format == "messages" {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = [
                "model": name, "system": instructions, "max_tokens": 4096,
                "messages": [["role": "user", "content": input]]
            ]
            if let reasoningEffort { body["output_config"] = ["effort": reasoningEffort] }
        } else if format == "chat" {
            body = [
                "model": name, "messages": [
                    ["role": "system", "content": instructions],
                    ["role": "user", "content": input]
                ]
            ]
            if let reasoningEffort { body["reasoning_effort"] = reasoningEffort }
        } else {
            body = [
                "model": name, "instructions": instructions, "input": input, "store": false,
                "tools": []
            ]
            // Hosted collaboration only. Never expose local tools or an API
            // credential to a child. Each request returns one proposed action.
            if official && multiAgent {
                request.setValue("responses_multi_agent=v1", forHTTPHeaderField: "OpenAI-Beta")
                body["multi_agent"] = ["enabled": true, "max_concurrent_subagents": 3]
                body["instructions"] = instructions + "\n" + """
                Use hosted subagents for independent checks when parallel work will help. Work only with
                the supplied data. For simple steps such as requesting more source, proceed directly.
                Only the root agent decides the next action. Reconcile findings into a single JSON action.
                """
            } else { body["tool_choice"] = "none" }
            if let reasoningEffort { body["reasoning"] = ["effort": reasoningEffort] }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes])
        let object = try send(request, timeout: timeout, limit: Self.responseLimit, effortSelected: reasoningEffort != nil)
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
        guard completed(object), var output = object["output"] as? [[String: Any]] else { throw Self.noText }
        if multiAgent {
            // Child text, intermediate commentary and orchestration events can
            // look like valid edit requests. None may reach the action parser.
            output = output.filter {
                $0["type"] as? String == "message" && $0["phase"] as? String == "final_answer"
                    && ($0["agent"] as? [String: Any])?["agent_name"] as? String == "/root"
            }
            guard output.count == 1 else {
                throw Failure("Multi-agent did not return a single final answer from the main agent. No action was taken.")
            }
        } else if output.contains(where: { $0["phase"] as? String == "final_answer" ||
                                           $0["phase"] as? String == "commentary" }) {
            // Never join commentary to a final JSON action. Preserve the
            // ordinary role, completion and content checks below.
            let messages = output.filter { $0["type"] as? String != "reasoning" }
            guard messages.allSatisfy({ item in
                item["type"] as? String == "message" && item["role"] as? String == "assistant" &&
                completed(item) && ["commentary", "final_answer"].contains(item["phase"] as? String ?? "") &&
                (item["agent"] == nil || item["agent"] is NSNull ||
                 (item["agent"] as? [String: Any])?["agent_name"] as? String == "/root")
            }) else { throw Self.noText }
            output = messages.filter { $0["phase"] as? String == "final_answer" }
            guard output.count == 1 else { throw Self.noText }
        }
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
        let progress: (String) -> Void
        init(limit: Int, progress: @escaping (String) -> Void) {
            self.limit = limit
            self.progress = progress
        }
        var data = Data()
        var failed = false
        var oversized = false

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                        totalBytesExpectedToSend expected: Int64) {
            if totalBytesSent == expected { progress("Waiting for reply…") }
            else if totalBytesSent == bytesSent { progress("Sending request…") }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
            task.cancel()
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard self.data.count + data.count <= limit else {
                oversized = true
                dataTask.cancel()
                return
            }
            if self.data.isEmpty && !data.isEmpty { progress("Receiving reply…") }
            self.data.append(data)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if error != nil { failed = true }
            finished.signal()
        }
    }
}
