import AVFoundation

/// Per-composer state. All callbacks run on the main queue.
final class WritingDictation {
    enum Event {
        case partial(String), segment(String), final(String), failed(String), level(Float)
    }

    static func separator(between left: String, and right: String) -> String {
        guard let a = left.last, let b = right.first, !a.isWhitespace, !b.isWhitespace,
              !b.isPunctuation, !"([“‘（".contains(a) else { return "" }
        return a.isASCII || b.isASCII ? " " : ""
    }

    // Only the unfinished phrase can be revised. Identical phrases spoken
    // twice are intentional and must not be deduplicated by text matching.
    struct Transcript {
        private(set) var confirmed = ""
        private var tail = ""
        var text: String { confirmed + WritingDictation.separator(between: confirmed, and: tail) + tail }

        mutating func update(_ phrase: String, commit: Bool) {
            let next = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            if !next.isEmpty { tail = next }
            if commit {
                confirmed = text
                tail = ""
            }
        }
    }

    protocol Source: AnyObject {
        func begin(_ locale: Locale, report: @escaping (Event) -> Void)
        func stop()
        func cancel()
    }

    private struct Unavailable: LocalizedError {
        let reason: String
        var errorDescription: String? {
            reason + " You can also use your Mac’s Dictation shortcut in the chat box (System Settings → Keyboard)."
        }
    }

    var onLevel: ((Float) -> Void)?
    private(set) var interruption: String?
    private var source: Source?
    private var stopping = false
    private var transcript = Transcript()
    private var partial: ((String) -> Void)?
    private var completion: ((Result<String, Error>) -> Void)?
    var isActive: Bool { source != nil }

    private let makeSource: () -> Source
    init() { makeSource = { Microphone() } }

    #if DICTATION_PROBE
    init(makeSource: @escaping () -> Source) { self.makeSource = makeSource }
    #endif

    func start(locale: Locale = Locale(identifier: "mul"), partial: @escaping (String) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {
        cancel()
        interruption = nil
        let input = makeSource()
        source = input
        self.partial = partial
        self.completion = completion
        input.begin(locale) { [weak self, weak input] event in
            guard let self, let input, self.source === input else { return }
            switch event {
            case .level(let value):
                if !self.stopping { self.onLevel?(value) }
            case .partial(let text):
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.transcript.update(text, commit: false)
                self.partial?(self.transcript.text)
            case .segment(let text):
                self.transcript.update(text, commit: true)
                if !self.transcript.confirmed.isEmpty { self.partial?(self.transcript.confirmed) }
            case .final(let text):
                self.transcript.update(text, commit: true)
                self.complete(self.transcript.confirmed)
            case .failed(let reason):
                self.interruption = reason
                self.complete(self.transcript.text, reason: reason)
            }
        }
    }

    func stop() {
        guard let input = source, !stopping else { return }
        stopping = true
        input.stop()
        // Wait for the final decode. The cancel control stays available.
    }

    private func complete(_ text: String, reason: String = "No speech was detected.") {
        let deliver = completion
        let draft = Self.tidy(text)
        cancel()
        if draft.isEmpty { deliver?(.failure(Unavailable(reason: reason))) }
        else { deliver?(.success(draft)) }
    }

    static func tidy(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(?i)(?<![a-z])latex(?![a-z])"#, with: "LaTeX", options: .regularExpression)
            .replacingOccurrences(of: #"(\p{Han}) *([a-zA-Z])"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"([a-zA-Z]) *(\p{Han})"#, with: "$1 $2", options: .regularExpression)
    }

    func cancel() {
        let old = source
        source = nil
        partial = nil
        completion = nil
        transcript = Transcript()
        stopping = false
        old?.cancel()
    }

    deinit { cancel() }
}

/// The microphone tap and the audio fixture tests use the same conversion
/// and streaming code. Only anonymous pipes connect the app and its worker.
final class DictationStream {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let conversion = DispatchQueue(label: "local.latexdesk.dictation-pcm", qos: .userInitiated)
    private let writer = DispatchQueue(label: "local.latexdesk.dictation-input", qos: .userInitiated)
    private let converter: AVAudioConverter
    private let mono: AVAudioFormat
    private var report: ((WritingDictation.Event) -> Void)?
    private var stopped = false
    private var closed = false // only touched on writer queue

    init?(format: AVAudioFormat) {
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000,
                                      channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: mono) else { return nil }
        self.converter = converter
        self.mono = mono
    }

    func begin(_ locale: Locale, executable: URL, model: URL,
               report: @escaping (WritingDictation.Event) -> Void) throws {
        let code = locale.languageCode ?? "mul"
        process.executableURL = executable
        process.arguments = [model.path, ["zh","en"].contains(code) ? code : "auto"]
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C", "HOME": NSHomeDirectory(),
                               "TMPDIR": NSTemporaryDirectory()]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        try process.run()
        self.report = report
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { try? reader.close() }
            var pending = Data()
            var bytes = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(reader.fileDescriptor, &bytes, bytes.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { break }
                pending.append(contentsOf: bytes.prefix(count))
                while let end = pending.firstIndex(of: 10) {
                    let line = pending[..<end]
                    pending.removeSubrange(...end)
                    guard let type = line.first, let text = String(data: line.dropFirst(), encoding: .utf8) else { continue }
                    if type == 70 { self?.deliver(.final(text)); return } // F
                    if type == 80 { self?.deliver(.partial(text)) } // P
                    if type == 83 { self?.deliver(.segment(text)) } // S
                }
            }
            self?.deliver(.failed("Local transcription ended early. Check the installation and try again."))
        }
    }

    private func deliver(_ event: WritingDictation.Event) {
        DispatchQueue.main.async { [weak self] in self?.report?(event) }
    }

    // AVAudioEngine owns the input buffer. Copy before leaving the tap.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let copy = AVAudioPCMBuffer(pcmFormat: buffer.format,
                                                                  frameCapacity: buffer.frameLength) else { return }
        copy.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            guard let a = from.mData, let b = to.mData, from.mDataByteSize <= to.mDataByteSize else { return }
            memcpy(b, a, Int(from.mDataByteSize))
        }
        conversion.async { [weak self] in self?.convert(copy) }
    }

    private func convert(_ buffer: AVAudioPCMBuffer?) {
        let length = Double(buffer?.frameLength ?? 0) * mono.sampleRate / converter.inputFormat.sampleRate
        guard let converted = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(ceil(length)) + 512) else { return }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, state in
            guard let buffer else { state.pointee = .endOfStream; return nil }
            if consumed { state.pointee = .noDataNow; return nil }
            consumed = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error else { deliver(.failed("Could not convert microphone audio.")); return }
        let n = Int(converted.frameLength)
        guard n > 0, let samples = converted.floatChannelData?[0] else { return }
        var sum: Float = 0
        for i in 0..<n { sum += samples[i] * samples[i] }
        let db = 10 * log10f(max(1e-10, sum / Float(n)))
        deliver(.level(min(1, max(0, (db + 58) / 46))))
        let data = Data(bytes: samples, count: n * MemoryLayout<Float>.size)
        writer.async { [weak self] in
            guard let self, !self.closed else { return }
            do { try self.input.fileHandleForWriting.write(contentsOf: data) }
            catch { self.deliver(.failed("Could not send audio to the local recognizer.")) }
        }
    }

    func finish() {
        guard !stopped else { return }
        stopped = true
        conversion.async { [weak self] in
            self?.convert(nil)
            self?.writer.async { [weak self] in self?.closeInput() }
        }
    }

    private func closeInput() {
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
    }

    func cancel() {
        report = nil
        if process.isRunning { process.terminate() }
        writer.async { self.closeInput() }
    }
}

private final class Microphone: WritingDictation.Source {
    private var report: ((WritingDictation.Event) -> Void)?
    private var stream: DictationStream?
    private var engine: AVAudioEngine?
    private var routeChange: NSObjectProtocol?

    func begin(_ locale: Locale, report: @escaping (WritingDictation.Event) -> Void) {
        self.report = report
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.report != nil else { return }
                guard allowed else {
                    self.report?(.failed("Allow Microphone access in Privacy & Security."))
                    return
                }
                self.listen(locale)
            }
        }
    }

    private func listen(_ locale: Locale) {
        let engine = AVAudioEngine()
        let mic = engine.inputNode
        let format = mic.outputFormat(forBus: 0)
        guard mic.inputFormat(forBus: 0).channelCount > 0, format.channelCount > 0, format.sampleRate > 0,
              let stream = DictationStream(format: format) else {
            report?(.failed("Select a microphone in System Settings → Sound."))
            return
        }
        guard let exe = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("DictationWorker"),
              let model = Bundle.main.url(forResource: "ggml-large-v3-turbo-q5_0", withExtension: "bin") else {
            report?(.failed("Local dictation files are missing. Reinstall LaTeX Desk."))
            return
        }
        do {
            try stream.begin(locale, executable: exe, model: model) { [weak self] event in self?.report?(event) }
        } catch {
            report?(.failed("Could not start local transcription."))
            return
        }
        self.stream = stream
        self.engine = engine
        mic.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak stream] buffer, _ in stream?.append(buffer) }
        engine.prepare()
        do { try engine.start() }
        catch { report?(.failed("The microphone could not start.")); return }
        routeChange = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                self?.report?(.failed("The audio input changed. Try again."))
            }
        }
    }

    private func endAudio() {
        if let routeChange { NotificationCenter.default.removeObserver(routeChange) }
        routeChange = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
    }

    func stop() {
        endAudio()
        if let stream { stream.finish() }
        else { report?(.failed("Dictation stopped before recording started.")) }
    }

    func cancel() {
        report = nil
        endAudio()
        stream?.cancel()
        stream = nil
    }
}
