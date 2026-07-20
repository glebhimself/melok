import Foundation

actor CodexAppServerClient {
    private let threadIdKey = "melok.codex.threadId"
    private var process: Process?
    private var inputHandle: FileHandle?
    private var outputBuffer = ""
    private var stderrBuffer = ""
    private var nextRequestId = 1
    private var pendingRequests: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var activeTurn: ActiveTurn?
    private var loadedThreadId: String?
    private var isInitialized = false
    private var diagnostics: [String] = []

    func resetThread() {
        UserDefaults.standard.removeObject(forKey: threadIdKey)
        loadedThreadId = nil
        activeTurn = nil
    }

    func testConnection() async throws -> String {
        resetDiagnostics(reason: "connection test")
        do {
            try await ensureServerIsReady()
            let result = try await request(method: "model/list", params: ["limit": 1, "includeHidden": false], timeoutSeconds: .seconds(12))
            let models = result["data"] as? [[String: Any]] ?? []
            let modelName = models.first?["displayName"] as? String ?? models.first?["id"] as? String ?? "Codex"
            return "Connected to Codex app-server. First available model: \(modelName).\n\nDiagnostics:\n\(diagnosticReport())"
        } catch {
            throw detailedError(error)
        }
    }

    func send(text: String, imageData: Data?) async throws -> String {
        resetDiagnostics(reason: "turn")
        var lastError: Error?

        for attempt in 1...2 {
            appendDiagnostic("turn attempt \(attempt) started")
            do {
                let result = try await sendOnce(text: text, imageData: imageData)
                appendDiagnostic("turn attempt \(attempt) completed")
                return result
            } catch {
                appendDiagnostic("turn attempt \(attempt) failed: \(error.localizedDescription)")
                lastError = error
                guard isRetryable(error), attempt < 2 else { break }
                restartServerForRetry()
                try? await Task.sleep(for: .seconds(attempt))
            }
        }

        throw detailedError(lastError ?? CodexAppServerError.server("Codex turn failed."))
    }

    private func sendOnce(text: String, imageData: Data?) async throws -> String {
        try await ensureServerIsReady()
        let threadId = try await currentThreadId()
        let imagePath = try saveImageIfNeeded(imageData)
        let prompt = buildPrompt(from: text, imagePath: imagePath)
        var inputItems: [[String: Any]] = [["type": "text", "text": prompt]]

        if let imagePath {
            inputItems.append(["type": "localImage", "path": imagePath])
        }

        return try await withCheckedThrowingContinuation { continuation in
            activeTurn = ActiveTurn(text: "", continuation: continuation)

            Task {
                do {
                    _ = try await self.request(method: "turn/start", params: await self.turnStartParams(threadId: threadId, inputItems: inputItems), timeoutSeconds: .seconds(12))
                    try? await Task.sleep(for: .seconds(30))
                    await self.expireActiveTurn()
                } catch {
                    await self.failActiveTurn(error.localizedDescription)
                }
            }
        }
    }

    private func ensureServerIsReady() async throws {
        if process == nil || process?.isRunning != true {
            appendDiagnostic("server not running; launching")
            try launchServer()
            isInitialized = false
            loadedThreadId = nil
        }

        if !isInitialized {
            _ = try await request(method: "initialize", params: [
                "clientInfo": [
                    "name": "melok",
                    "title": "Melok",
                    "version": "0.1.0"
                ]
            ], timeoutSeconds: .seconds(12))
            try sendNotification(method: "initialized", params: [:])
            isInitialized = true
            appendDiagnostic("server initialized")
        }
    }

    private func currentThreadId() async throws -> String {
        if let loadedThreadId {
            return loadedThreadId
        }

        if let existing = UserDefaults.standard.string(forKey: threadIdKey), !existing.isEmpty {
            do {
                var resumeParams = threadConfigurationParams()
                resumeParams["threadId"] = existing
                _ = try await request(method: "thread/resume", params: resumeParams, timeoutSeconds: .seconds(12))
                loadedThreadId = existing
                return existing
            } catch {
                UserDefaults.standard.removeObject(forKey: threadIdKey)
                loadedThreadId = nil
            }
        }

        let response = try await request(method: "thread/start", params: threadConfigurationParams(), timeoutSeconds: .seconds(12))
        guard
            let thread = response["thread"] as? [String: Any],
            let threadId = thread["id"] as? String
        else {
            throw CodexAppServerError.invalidResponse("Codex did not return a thread id.")
        }
        UserDefaults.standard.set(threadId, forKey: threadIdKey)
        loadedThreadId = threadId
        return threadId
    }

    private func request(method: String, params: [String: Any], timeoutSeconds: Duration = .seconds(20)) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            let id = nextRequestId
            nextRequestId += 1
            pendingRequests[id] = continuation
            appendDiagnostic("request #\(id) -> \(method) params=\(summarizeParams(params))")

            do {
                try writeJSON(["method": method, "id": id, "params": params])
            } catch {
                pendingRequests.removeValue(forKey: id)
                continuation.resume(throwing: error)
                return
            }

            Task {
                try? await Task.sleep(for: timeoutSeconds)
                await self.expireRequest(id: id, method: method)
            }
        }
    }

    @discardableResult
    private func sendRequest(method: String, params: [String: Any]) throws -> Int {
        let id = nextRequestId
        nextRequestId += 1
        try writeJSON(["method": method, "id": id, "params": params])
        return id
    }

    private func sendNotification(method: String, params: [String: Any]) throws {
        try writeJSON(["method": method, "params": params])
    }

    private func writeJSON(_ object: [String: Any]) throws {
        guard let inputHandle, process?.isRunning == true else {
            appendDiagnostic("write blocked: app-server is not running")
            throw CodexAppServerError.notRunning
        }
        let data = try JSONSerialization.data(withJSONObject: object)
        guard var line = String(data: data, encoding: .utf8) else { throw CodexAppServerError.encodingFailed }
        line.append("\n")
        guard let lineData = line.data(using: .utf8) else { throw CodexAppServerError.encodingFailed }
        inputHandle.write(lineData)
    }

    private func launchServer() throws {
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        let codexPath = UserDefaults.standard.string(forKey: "melok.codex.path")?.trimmingCharacters(in: .whitespacesAndNewlines)

        stderrBuffer = ""
        outputBuffer = ""

        if let executableURL = resolvedCodexExecutableURL(configuredPath: codexPath) {
            appendDiagnostic("launching codex directly: \(executableURL.path)")
            process.executableURL = executableURL
            process.arguments = ["app-server"]
            process.environment = environmentWithCommonShellPaths()
        } else {
            appendDiagnostic("launching codex through /usr/bin/env")
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["codex", "app-server"]
            process.environment = environmentWithCommonShellPaths()
        }

        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            let reason = process.terminationReason == .exit ? "exit" : "uncaughtSignal"
            Task { await self?.handleServerExit(status: status, reason: reason) }
        }

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { await self?.handleOutputData(data) }
        }

        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { await self?.handleStderr(text) }
        }

        do {
            try process.run()
        } catch {
            throw CodexAppServerError.launchFailed(error.localizedDescription)
        }

        self.process = process
        self.inputHandle = stdin.fileHandleForWriting
    }

    private func handleOutputData(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return }
        outputBuffer.append(text)

        while let newline = outputBuffer.firstIndex(of: "\n") {
            let line = String(outputBuffer[..<newline])
            outputBuffer.removeSubrange(...newline)
            handleLine(line)
        }
    }

    private func handleLine(_ line: String) {
        guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard
            let data = line.data(using: .utf8),
            let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            stderrBuffer.append(line)
            stderrBuffer.append("\n")
            return
        }

        let method = message["method"] as? String
        let requestId = message["id"] as? Int

        if let id = requestId, method == nil {
            if let continuation = pendingRequests.removeValue(forKey: id) {
                if let error = message["error"] as? [String: Any] {
                    let message = error["message"] as? String ?? "Codex request failed."
                    appendDiagnostic("response #\(id) error: \(message)")
                    continuation.resume(throwing: CodexAppServerError.server(message))
                } else {
                    appendDiagnostic("response #\(id) ok keys=\((message["result"] as? [String: Any])?.keys.sorted().joined(separator: ",") ?? "none")")
                    continuation.resume(returning: message["result"] as? [String: Any] ?? [:])
                }
            }
            return
        }

        guard let method else { return }
        let params = message["params"] as? [String: Any] ?? [:]
        appendDiagnostic("event <- \(method) keys=\(params.keys.sorted().joined(separator: ","))")

        switch method {
        case "item/agentMessage/delta":
            let delta = params["delta"] as? String ?? params["text"] as? String ?? ""
            activeTurn?.text.append(delta)
        case "item/completed":
            if let item = params["item"] as? [String: Any], item["type"] as? String == "agentMessage", let text = item["text"] as? String, !text.isEmpty {
                activeTurn?.text = text
            }
        case "turn/completed":
            completeActiveTurn(params: params)
        case "error":
            let error = params["error"] as? [String: Any]
            if let message = error?["message"] as? String {
                stderrBuffer.append(message)
                stderrBuffer.append("\n")
            }
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            respondToApprovalRequest(id: requestId)
        default:
            break
        }
    }

    private func completeActiveTurn(params: [String: Any]) {
        guard let activeTurn else { return }
        self.activeTurn = nil

        if let turn = params["turn"] as? [String: Any] {
            appendDiagnostic("turn completed status=\(turn["status"] as? String ?? "unknown") keys=\(turn.keys.sorted().joined(separator: ","))")
        }

        if let turn = params["turn"] as? [String: Any], turn["status"] as? String == "failed" {
            let error = turn["error"] as? [String: Any]
            let message = error?["message"] as? String ?? "Codex turn failed."
            activeTurn.continuation.resume(throwing: CodexAppServerError.server(message))
            return
        }

        let text = activeTurn.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            activeTurn.continuation.resume(throwing: CodexAppServerError.invalidResponse("Codex completed without a text reply."))
        } else {
            activeTurn.continuation.resume(returning: text)
        }
    }

    private func failActiveTurn(_ message: String) {
        guard let activeTurn else { return }
        self.activeTurn = nil
        activeTurn.continuation.resume(throwing: CodexAppServerError.server(message))
    }

    private func expireRequest(id: Int, method: String) {
        guard let continuation = pendingRequests.removeValue(forKey: id) else { return }
        let diagnostic = stderrBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = diagnostic.isEmpty ? "" : " Last output: \(diagnostic)"
        continuation.resume(throwing: CodexAppServerError.timeout("Timed out waiting for Codex app-server response to \(method).\(suffix)"))
    }

    private func expireActiveTurn() {
        guard let activeTurn else { return }
        self.activeTurn = nil
        activeTurn.continuation.resume(throwing: CodexAppServerError.timeout("Timed out waiting for Codex to finish the turn."))
    }

    private func respondToApprovalRequest(id: Int?) {
        guard let id else { return }
        try? writeJSON(["id": id, "result": ["decision": "decline"]])
    }

    private func handleStderr(_ text: String) {
        appendDiagnostic("stderr: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        stderrBuffer.append(text)
        if stderrBuffer.count > 4_000 {
            stderrBuffer.removeFirst(stderrBuffer.count - 4_000)
        }
    }

    private func restartServerForRetry() {
        appendDiagnostic("restarting app-server for retry")
        activeTurn = nil
        loadedThreadId = nil
        isInitialized = false
        UserDefaults.standard.removeObject(forKey: threadIdKey)
        inputHandle = nil
        process?.terminationHandler = nil
        if process?.isRunning == true {
            process?.terminate()
        }
        process = nil
    }

    private func isRetryable(_ error: Error) -> Bool {
        let message = error.localizedDescription.lowercased()
        return message.contains("reconnecting")
            || message.contains("stream disconnected")
            || message.contains("timed out")
            || message.contains("network")
            || message.contains("connection")
    }

    private func handleServerExit(status: Int32, reason: String) {
        appendDiagnostic("app-server process exited status=\(status) reason=\(reason)")
        let diagnostic = stderrBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        process = nil
        inputHandle = nil
        isInitialized = false
        loadedThreadId = nil

        let error = diagnostic.isEmpty ? CodexAppServerError.notRunning : CodexAppServerError.server(diagnostic)
        for continuation in pendingRequests.values {
            continuation.resume(throwing: error)
        }
        pendingRequests.removeAll()
        failActiveTurn(diagnostic.isEmpty ? "Codex app-server stopped." : diagnostic)
    }

    private func resetDiagnostics(reason: String) {
        diagnostics.removeAll()
        appendDiagnostic("diagnostics reset: \(reason)")
        appendDiagnostic("codexPath=\(configuredCodexPathForDiagnostics())")
        appendDiagnostic("model=\(UserDefaults.standard.string(forKey: "melok.codex.model") ?? "<default>")")
        appendDiagnostic("cwd=\(workingDirectoryPath())")
    }

    private func appendDiagnostic(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        diagnostics.append("[\(timestamp)] \(message)")
        if diagnostics.count > 80 {
            diagnostics.removeFirst(diagnostics.count - 80)
        }
    }

    private func detailedError(_ error: Error) -> CodexAppServerError {
        CodexAppServerError.detailed(message: error.localizedDescription, diagnostics: diagnosticReport())
    }

    private func diagnosticReport() -> String {
        var sections = [diagnostics.joined(separator: "\n")]
        let stderr = stderrBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty {
            sections.append("stderr tail:\n\(stderr)")
        }
        return sections.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private func configuredCodexPathForDiagnostics() -> String {
        let configured = UserDefaults.standard.string(forKey: "melok.codex.path")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = resolvedCodexExecutableURL(configuredPath: configured) {
            return url.path
        }
        return "PATH lookup via /usr/bin/env codex"
    }

    private func resolvedCodexExecutableURL(configuredPath: String?) -> URL? {
        var candidates: [String] = []
        if let configuredPath, !configuredPath.isEmpty {
            candidates.append(configuredPath)
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        candidates.append("\(home)/.local/bin/codex")
        candidates.append("/opt/homebrew/bin/codex")
        candidates.append("/usr/local/bin/codex")
        candidates.append("/usr/bin/codex")

        return candidates.first { path in
            FileManager.default.isExecutableFile(atPath: path)
        }.map { URL(fileURLWithPath: $0) }
    }

    private func summarizeParams(_ params: [String: Any]) -> String {
        params.keys.sorted().map { key in
            if key == "input" {
                return "input=<\((params[key] as? [[String: Any]])?.count ?? 0) item(s)>"
            }
            if key.lowercased().contains("image") || key.lowercased().contains("path") {
                return "\(key)=<redacted>"
            }
            return "\(key)=\(params[key] ?? "nil")"
        }.joined(separator: ",")
    }

    private func threadConfigurationParams() -> [String: Any] {
        var params: [String: Any] = [
            "cwd": workingDirectoryPath(),
            "approvalPolicy": "never",
            "sandbox": "read-only",
            "personality": "friendly",
            "serviceName": "melok"
        ]

        let model = UserDefaults.standard.string(forKey: "melok.codex.model")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let model, !model.isEmpty {
            params["model"] = model
        }
        return params
    }

    private func turnStartParams(threadId: String, inputItems: [[String: Any]]) -> [String: Any] {
        var params: [String: Any] = [
            "threadId": threadId,
            "input": inputItems,
            "cwd": workingDirectoryPath(),
            "approvalPolicy": "never",
            "sandboxPolicy": [
                "type": "readOnly",
                "access": ["type": "fullAccess"]
            ],
            "effort": "low",
            "summary": "concise",
            "personality": "friendly"
        ]

        let model = UserDefaults.standard.string(forKey: "melok.codex.model")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let model, !model.isEmpty {
            params["model"] = model
        }
        return params
    }

    private func workingDirectoryPath() -> String {
        let configured = UserDefaults.standard.string(forKey: "melok.codex.cwd")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let configured, !configured.isEmpty {
            return configured
        }
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    private func saveImageIfNeeded(_ imageData: Data?) throws -> String? {
        guard let imageData else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("melok-captures", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("capture-\(UUID().uuidString).png")
        try imageData.write(to: fileURL, options: .atomic)
        return fileURL.path
    }

    private func buildPrompt(from text: String, imagePath: String?) -> String {
        var prompt = "Answer briefly in plain text only. Use no more than two short paragraphs. Do not use tables, markdown syntax, images, code fences, or non-plain-text formatting."
        prompt += "\n\nUser request: \(text)"
        if let imagePath {
            prompt += "\n\nA selected screen region is attached as a local image at: \(imagePath)."
        }
        return prompt
    }

    private func environmentWithCommonShellPaths() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let commonPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existingPath = environment["PATH"], !existingPath.isEmpty {
            environment["PATH"] = "\(commonPath):\(existingPath)"
        } else {
            environment["PATH"] = commonPath
        }
        return environment
    }
}

private struct ActiveTurn {
    var text: String
    let continuation: CheckedContinuation<String, Error>
}

enum CodexAppServerError: LocalizedError {
    case notRunning
    case encodingFailed
    case launchFailed(String)
    case server(String)
    case invalidResponse(String)
    case timeout(String)
    case detailed(message: String, diagnostics: String)

    var errorDescription: String? {
        switch self {
        case .notRunning:
            "Codex app-server is not running. Make sure Codex CLI is installed and you are logged in."
        case .encodingFailed:
            "Could not encode a Codex app-server message."
        case .launchFailed(let message):
            "Could not launch codex app-server: \(message)"
        case .server(let message), .invalidResponse(let message), .timeout(let message):
            message
        case .detailed(let message, let diagnostics):
            "\(message)\n\nDiagnostics:\n\(diagnostics)"
        }
    }
}
