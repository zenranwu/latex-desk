import AVFoundation

/// No microphone or network. Drive the app's conversion, level meter,
/// pipes, inference worker and transcript with synthesized speech.
@main enum DictationAudioProbe {
    static func main() throws {
        let args = CommandLine.arguments
        setbuf(stdout, nil)
        let worker = URL(fileURLWithPath: args[1]), model = URL(fileURLWithPath: args[2])
        let sample = URL(fileURLWithPath: args[3], isDirectory: true)
        let cases = [("mixed", ["检查", "abstract", "conclusion", "PDF"]),
                     ("english", ["abstract", "equations"]), ("chinese", ["论文", "摘要"]), ("silence", []),
                     ("alternating", ["摘要", "equations", "摘要"]),
                     ("backlog", ["摘要", "equations", "conclusion", "conclusion", "equations", "摘要"])]
        for (name, words) in cases {
            let audio = try AVAudioFile(forReading: sample.appendingPathComponent(name + ".wav"))
            let format = audio.processingFormat
            let stream = DictationStream(format: format)!
            var final: String?, partials = 0, levels = [Float]()
            var transcript = WritingDictation.Transcript()
            var sealed = [String]()
            let start = Date()
            try stream.begin(Locale(identifier:"mul"), executable: worker, model: model) { event in
                precondition(Thread.isMainThread)
                switch event {
                case .level(let x): levels.append(x)
                case .partial(let text):
                    transcript.update(text, commit: false)
                    if !text.isEmpty { partials += 1 }
                case .segment(let text):
                    transcript.update(text, commit: true)
                    if !text.isEmpty { sealed.append(text) }
                case .final(let text):
                    transcript.update(text, commit: true)
                    final = WritingDictation.tidy(transcript.text)
                case .failed(let error): fatalError(error)
                }
            }
            while audio.framePosition < audio.length {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
                try audio.read(into: buffer)
                stream.append(buffer)
                if name == "mixed" || name == "english" || name == "alternating" {
                    RunLoop.main.run(until: Date().addingTimeInterval(Double(buffer.frameLength) / format.sampleRate))
                }
            }
            let live = partials
            stream.finish()
            while final == nil {
                precondition(Date().timeIntervalSince(start) < 90, "Worker did not finish")
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
            stream.cancel()
            let text = final!
            print("\(name) · \(live) live previews · \(sealed.count) sealed · \(levels.count) levels · \(text)")
            precondition(!levels.isEmpty && levels.allSatisfy { (0...1).contains($0) })
            if name == "silence" {
                precondition(text.isEmpty && levels.max() == 0)
            } else {
                precondition(levels.max()! > 0.1 && words.allSatisfy { text.localizedCaseInsensitiveContains($0) },
                             "Unexpected \(name) result: \(text)")
            }
            if name == "mixed" { precondition(partials > 0) }
            if name == "english" { precondition(live > 0, "No live preview from a warm worker") }
            if name == "alternating" || name == "backlog" {
                precondition(sealed.count == (name == "backlog" ? words.count : words.count - 1),
                             "\(name) phrase boundaries: \(sealed)")
                var rest = text[...]
                for word in words {
                    guard let match = rest.range(of: word, options: .caseInsensitive)
                        else { fatalError("Phrase missing or out of order in \(name)") }
                    rest = rest[match.upperBound...]
                }
                for word in Set(words) {
                    let count = text.lowercased().components(separatedBy: word).count - 1
                    precondition(count == words.filter { $0 == word }.count, "Unexpected repetition in \(name)")
                }
            }
        }
    }
}
