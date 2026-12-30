import AVFoundation
import Speech

/// Per-composer state. All callbacks run on the main queue. Each partial
/// replaces the previous hypothesis, and only the final result is a draft.
final class WritingDictation {
    enum Event {
        case partial(String), final(String), failed(String)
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

    private var source: Source?
    private var stopping = false
    private var latest = ""
    private var partial: ((String) -> Void)?
    private var completion: ((Result<String, Error>) -> Void)?
    var isActive: Bool { source != nil }

    private let makeSource: () -> Source
    init() { makeSource = { Microphone() } }

    #if DICTATION_PROBE
    init(makeSource: @escaping () -> Source) { self.makeSource = makeSource }
    #endif

    func start(locale: Locale = .current, partial: @escaping (String) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {
        cancel()
        let input = makeSource()
        source = input
        self.partial = partial
        self.completion = completion
        input.begin(locale) { [weak self, weak input] event in
            guard let self, let input, self.source === input else { return }
            switch event {
            case .partial(let text):
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.latest = text
                self.partial?(text)
            case .final(let text):
                self.complete(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? self.latest : text)
            case .failed(let reason):
                self.complete(self.latest, reason: reason)
            }
        }
    }

    func stop() {
        guard let input = source, !stopping else { return }
        stopping = true
        input.stop()
        // Recording has stopped. Keep the last hypothesis if Speech never
        // delivers a final callback. This does not limit how long you can talk.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak input] in
            guard let self, let input, self.source === input else { return }
            self.complete(self.latest)
        }
    }

    private func complete(_ text: String, reason: String = "No speech was detected.") {
        let deliver = completion
        let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
        cancel()
        if draft.isEmpty { deliver?(.failure(Unavailable(reason: reason))) }
        else { deliver?(.success(draft)) }
    }

    func cancel() {
        let old = source
        source = nil
        partial = nil
        completion = nil
        latest = ""
        stopping = false
        old?.cancel()
    }

    deinit { cancel() }
}

/// Created by a user click only. No audio files, API clients or cloud fallback.
private final class Microphone: WritingDictation.Source {
    private var report: ((WritingDictation.Event) -> Void)?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var engine: AVAudioEngine?
    private var routeChange: NSObjectProtocol?

    func begin(_ locale: Locale, report: @escaping (WritingDictation.Event) -> Void) {
        self.report = report
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            report(.failed("On-device speech recognition is unavailable for this language."))
            return
        }
        self.recognizer = recognizer
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.report != nil else { return }
                guard status == .authorized else {
                    self.report?(.failed("Allow Speech Recognition in Privacy & Security."))
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
                    DispatchQueue.main.async {
                        guard let self, self.report != nil else { return }
                        guard allowed else {
                            self.report?(.failed("Allow Microphone access in Privacy & Security."))
                            return
                        }
                        self.listen()
                    }
                }
            }
        }
    }

    private func listen() {
        guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            report?(.failed("On-device speech recognition is unavailable."))
            return
        }
        let engine = AVAudioEngine()
        let mic = engine.inputNode
        let hardware = mic.inputFormat(forBus: 0)
        guard hardware.channelCount > 0, hardware.sampleRate > 0,
              mic.outputFormat(forBus: 0).channelCount > 0, mic.outputFormat(forBus: 0).sampleRate > 0 else {
            report?(.failed("Select a microphone in System Settings → Sound."))
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if #available(macOS 13, *) { request.addsPunctuation = true }
        self.request = request
        self.engine = engine
        mic.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in request.append(buffer) }
        engine.prepare()
        do { try engine.start() }
        catch {
            report?(.failed("The microphone could not start."))
            return
        }
        routeChange = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // AVAudioEngine must not be torn down inside its notification.
            DispatchQueue.main.async { [weak self] in
                self?.report?(.failed("The audio input changed. Try again."))
            }
        }
        recognizer.queue = .main
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self, self.report != nil else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                self.report?(result.isFinal ? .final(text) : .partial(text))
            }
            if error != nil { self.report?(.failed("On-device transcription was interrupted.")) }
        }
    }

    private func endAudio() {
        if let routeChange { NotificationCenter.default.removeObserver(routeChange) }
        routeChange = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request?.endAudio()
        request = nil
    }

    func stop() {
        endAudio()
        if let task { task.finish() }
        else { report?(.failed("Dictation stopped before recording started.")) }
    }

    func cancel() {
        report = nil
        endAudio()
        task?.cancel()
        task = nil
        recognizer = nil
    }
}
