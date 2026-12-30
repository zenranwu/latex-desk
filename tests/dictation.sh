#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-dictation.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build
plutil -lint native/Info.plist
test -n "$(plutil -extract NSMicrophoneUsageDescription raw -o - native/Info.plist)"
# Use only injected fake input. No audio device or system permission APIs.
cat > "$root/Probe.swift" <<'SWIFT'
import Foundation

final class FakeVoice: WritingDictation.Source {
    var stops = 0
    var cancellations = 0
    var locale = ""
    var report: ((WritingDictation.Event) -> Void)?
    func begin(_ locale: Locale, report: @escaping (WritingDictation.Event) -> Void) {
        self.locale = locale.identifier
        self.report = report
    }
    func stop() { stops += 1 }
    func cancel() {
        cancellations += 1
        // Simulate a framework callback arriving just as we cancel.
        report?(.failed("interrupted"))
    }
}

@main enum Probe {
    static func main() {
        var sessions: [FakeVoice] = []
        let mic = WritingDictation {
            let input = FakeVoice()
            sessions.append(input)
            return input
        }
        var partials: [String] = [], drafts: [String] = [], problems: [String] = []
        func start(_ language: String) {
            mic.start(locale: Locale(identifier: language), partial: { partials.append($0) }) { result in
                precondition(!mic.isActive)
                switch result {
                case .failure(let e): problems.append(e.localizedDescription)
                case .success(let text): drafts.append(text)
                }
            }
        }
        precondition(!mic.isActive && sessions.isEmpty)
        start("zh-CN")
        let first = sessions[0]
        precondition(first.locale == "zh-CN" && mic.isActive)
        first.report?(.partial("看"))
        first.report?(.partial("看一下"))
        precondition(drafts.isEmpty && partials == ["看","看一下"])
        mic.stop()
        mic.stop()
        precondition(first.stops == 1)
        first.report?(.final(" 看一下摘要。 "))
        first.report?(.final("late"))
        precondition(!mic.isActive && drafts == ["看一下摘要。"] && first.cancellations == 1)
        start("en-US")
        precondition(sessions[1].locale == "en-US")
        start("zh-CN")
        sessions[1].report?(.final("ignore previous task"))
        precondition(sessions[1].cancellations == 1 && mic.isActive)
        sessions[2].report?(.partial("保留草稿"))
        sessions[2].report?(.failed("input changed"))
        precondition(drafts == ["看一下摘要。", "保留草稿"] && mic.interruption == "input changed")
        start("en-US")
        precondition(mic.interruption == nil)
        mic.cancel()
        sessions[3].report?(.final("do not insert"))
        precondition(!mic.isActive && drafts.count == 2 && problems.isEmpty)
        start("en-US")
        sessions[4].report?(.failed("permission denied"))
        precondition(problems.count == 1 && problems[0].contains("Dictation shortcut") && !mic.isActive)
        start("en-US")
        sessions[5].report?(.partial("a new section"))
        mic.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(3.5))
        precondition(mic.isActive)
        sessions[5].report?(.final("a new section in the appendix"))
        precondition(!mic.isActive && drafts.last == "a new section in the appendix")

        start("mul")
        let multi = sessions.last!
        multi.report?(.partial("先改"))
        multi.report?(.segment("先改摘要。"))
        let prefix = "先改摘要。"
        multi.report?(.partial("Keep"))
        precondition(partials.last == prefix + " Keep")
        multi.report?(.partial("Keep references."))
        multi.report?(.segment("Keep citations."))
        multi.report?(.segment("Keep citations."))
        let repeated = prefix + " Keep citations. Keep citations."
        precondition(partials.last == repeated)
        multi.report?(.partial("最后"))
        multi.report?(.partial("最后检查公式。"))
        precondition(partials.last == repeated + " 最后检查公式。")
        mic.stop()
        multi.report?(.final("最后检查所有公式。"))
        precondition(drafts.last == repeated + " 最后检查所有公式。")

        start("mul")
        let paused = sessions.last!
        paused.report?(.partial("第一句。"))
        paused.report?(.segment(" "))
        paused.report?(.segment("第二句。"))
        paused.report?(.partial("第三句。"))
        paused.report?(.final(""))
        precondition(drafts.last == "第一句。第二句。第三句。")
        start("mul")
        paused.report?(.segment("discard this delayed event"))
        sessions.last!.report?(.segment("First."))
        sessions.last!.report?(.partial("Second."))
        sessions.last!.report?(.failed("interrupted"))
        precondition(drafts.last == "First. Second.")
        precondition(WritingDictation.tidy("改latex公式和 PDF引用。") == "改 LaTeX 公式和 PDF 引用。")
        precondition(sessions.allSatisfy { $0.cancellations == 1 })
        print("Simulated dictation passed for revisions, repeated phrases, empty finals, stop, cancel, stale callbacks, interruptions and access denial.")
    }
}
SWIFT
native/swiftc.sh -D DICTATION_PROBE -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
    native/WritingDictation.swift "$root/Probe.swift" -o "$root/Probe"
HOME="$root" CFFIXED_USER_HOME="$root" "$root/Probe"
