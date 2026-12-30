import AVFoundation

/// No microphone or network. Drive the app's conversion, level meter,
/// pipes and inference worker with a synthesized phrase at a time.
@main enum DictationAudioProbe {
    static func main() throws {
        let args = CommandLine.arguments
        let worker = URL(fileURLWithPath: args[1]), model = URL(fileURLWithPath: args[2])
        let sample = URL(fileURLWithPath: args[3], isDirectory: true)
        let cases = [("mixed", ["检查", "abstract", "conclusion", "PDF"]),
                     ("english", ["abstract", "equations"]), ("chinese", ["论文", "摘要"]), ("silence", [])]
        for (name, words) in cases {
            let audio = try AVAudioFile(forReading: sample.appendingPathComponent(name + ".wav"))
            let format = audio.processingFormat
            let stream = DictationStream(format: format)!
            var final: String?, partials = 0, levels = [Float]()
            let start = Date()
            try stream.begin(Locale(identifier:"mul"), executable: worker, model: model) { event in
                precondition(Thread.isMainThread)
                switch event {
                case .level(let x): levels.append(x)
                case .partial(let text):
                    if !text.isEmpty { partials += 1 }
                case .final(let text): final = WritingDictation.tidy(text)
                case .failed(let error): fatalError(error)
                }
            }
            while audio.framePosition < audio.length {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
                try audio.read(into: buffer)
                stream.append(buffer)
                if name == "mixed" || name == "english" {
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
            print("\(name) · \(live) live previews · \(levels.count) levels · \(text)")
            precondition(!levels.isEmpty && levels.allSatisfy { (0...1).contains($0) })
            if name == "silence" {
                precondition(text.isEmpty && levels.max() == 0)
            } else {
                precondition(levels.max()! > 0.1 && words.allSatisfy { text.localizedCaseInsensitiveContains($0) },
                             "Unexpected \(name) result: \(text)")
            }
            if name == "mixed" { precondition(partials > 0) }
            if name == "english" { precondition(live > 0, "No live preview from a warm worker") }
        }
    }
}
