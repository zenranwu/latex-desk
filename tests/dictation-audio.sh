#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/desk-synthetic.XXXXXX)"
trap 'rm -rf "$root"' EXIT
worker="${1:-$PWD/build/speech/DictationWorker}"
model="${2:-$PWD/build/speech/ggml-large-v3-turbo-q5_0.bin}"
[[ -x "$worker" && -f "$model" ]]
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
    native/WritingDictation.swift tests/DictationAudioProbe.swift -o "$root/Probe"
# Render directly to temporary files. Never open an input or output device.
say -v Tingting -o "$root/mixed.aiff" '请帮我检查 abstract 和 conclusion 的逻辑，保留所有的 LaTeX 公式和 PDF 引用。'
say -v Tingting -o "$root/chinese.aiff" '请帮我把这篇论文的摘要改得更简洁一些。'
say -v Samantha -o "$root/english.aiff" 'Please revise the abstract and preserve all the equations.'
for language in mixed chinese english; do
  afconvert -f WAVE -d LEI16@48000 -c 2 "$root/$language.aiff" "$root/$language.wav"
done
python3 - "$root" <<'PY'
import sys,wave
with wave.open(sys.argv[1]+'/silence.wav','wb') as f:
    f.setparams((1,2,16000,0,'NONE',''))
    f.writeframes(bytes(2*16000*2))
# Alternate languages and repeat a phrase deliberately. Feed the longer
# recording faster than real time to exercise a backed-up pipe and EOF.
for name, phrases in [('alternating', ['chinese', 'english', 'chinese']),
                      ('backlog', ['chinese', 'english', 'mixed', 'mixed', 'english', 'chinese'])]:
    with wave.open(sys.argv[1]+'/'+name+'.wav', 'wb') as output:
        output.setparams((2,2,48000,0,'NONE',''))
        for i, phrase in enumerate(phrases):
            if i or name == 'backlog':
                output.writeframes(bytes(48000*4))
            with wave.open(sys.argv[1]+'/'+phrase+'.wav','rb') as part:
                output.writeframes(part.readframes(part.getnframes()))
        if name == 'backlog':
            output.writeframes(bytes(2*48000*4))
PY
"$root/Probe" "$worker" "$model" "$root"
