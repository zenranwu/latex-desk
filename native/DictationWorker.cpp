// A private, per-recording worker. stdin = mono float32 PCM at 16 kHz;
// stdout = P (replace current phrase), S (seal phrase), F (last phrase).
// Each line carries only that phrase as UTF-8 followed by LF.
// Audio and transcripts stay in memory. The worker has no file output.
#include "whisper.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <string>
#include <vector>
#include <unistd.h>
#include <sys/ioctl.h>

namespace {
constexpr int rate = WHISPER_SAMPLE_RATE;
constexpr int frame = rate / 50;

float energy(const float *p, int n) {
    float sum = 0;
    for (int i = 0; i < n; ++i) sum += p[i] * p[i];
    return std::sqrt(sum / n);
}

// Inspect every frame, even while inference is catching up. Only previews
// may be skipped. Leave half the pause as pre-roll for the next phrase.
struct Phrase {
    int scanned = 0, lastVoice = 0, best = 0;
    float peak = 0, lowest = 1e6f;

    int boundary(const std::vector<float> &audio) {
        while (scanned + frame <= static_cast<int>(audio.size())) {
            const float rms = energy(&audio[scanned], frame);
            scanned += frame;
            peak = std::max(rms, peak * .995f);
            const float floor = std::clamp(peak * .08f, .0025f, .012f);
            if (rms > floor) lastVoice = scanned;
            const int quiet = scanned - lastVoice;
            // A short gap is common between an acronym and a Chinese word.
            if (lastVoice && quiet >= rate / 2) return lastVoice + quiet / 2;
            // For uninterrupted speech or a noisy room, bound the amount
            // of text subject to revision. Prefer a low-energy gap.
            if (scanned >= 9 * rate && rms < lowest) {
                best = scanned - frame / 2;
                lowest = rms;
            }
            if (scanned >= 12 * rate) return best;
        }
        return 0;
    }
};

void emit(char type, const std::string &text) {
    std::printf("%c%s\n", type, text.c_str());
    std::fflush(stdout);
}

bool transcribe(whisper_context *ctx, const char *language, const float *pcm, int n, std::string &text) {
    int voiced = 0, last = 0;
    for (int i = 0; i + frame <= n; i += frame) {
        if (energy(pcm + i, frame) > .0025f) { voiced += frame; last = i + frame; }
    }
    if (voiced < rate / 10) return true;
    n = std::min(n, last + rate / 2);
    auto params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language = language;
    params.translate = false;
    params.no_context = true;
    params.no_timestamps = true;
    params.suppress_nst = true;
    params.temperature_inc = 0;
    params.greedy.best_of = 1;
    params.print_progress = params.print_realtime = params.print_timestamps = false;
    params.n_threads = 4;
    // A short fixed vocabulary hint, never taken from an open document.
    params.initial_prompt = "简体中文与 English，LaTeX，PDF，abstract，introduction，conclusion。";
    if (whisper_full(ctx, params, pcm, n) != 0) return false;
    for (int i = 0; i < whisper_full_n_segments(ctx); ++i) {
        if (whisper_full_get_segment_no_speech_prob(ctx, i) < .8f)
            text += whisper_full_get_segment_text(ctx, i);
    }
    for (auto &c : text) if (c == '\n' || c == '\r' || c == '\t') c = ' ';
    text.erase(0, text.find_first_not_of(' '));
    text.erase(text.find_last_not_of(' ') + 1);
    return true;
}
} // namespace

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    const std::string language = argv[2];
    if (language != "auto" && language != "zh" && language != "en") return 2;
    whisper_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
    auto config = whisper_context_default_params();
    using Context = std::unique_ptr<whisper_context, decltype(&whisper_free)>;
    Context context(whisper_init_from_file_with_params(argv[1], config), whisper_free);
    if (!context && config.use_gpu) {
        config.use_gpu = false;
        context.reset(whisper_init_from_file_with_params(argv[1], config));
    }
    if (!context) return 3;
    std::vector<float> audio;
    Phrase phrase;
    size_t rendered = 0;
    int previewSamples = 0;
    for (;;) {
        float block[1024];
        const auto count = std::fread(block, sizeof(float), 1024, stdin);
        if (std::ferror(stdin)) return 4;
        const bool done = std::feof(stdin);
        audio.insert(audio.end(), block, block + count);
        while (int split = phrase.boundary(audio)) {
            std::string part;
            if (!transcribe(context.get(), argv[2], audio.data(), split, part)) return 5;
            // An empty decode seals the last nonempty preview in the app.
            // Consume exactly that audio, even if a quiet cut fell earlier.
            if (part.empty() && previewSamples) split = previewSamples;
            emit('S', part);
            audio.erase(audio.begin(), audio.begin() + split);
            phrase = {};
            rendered = 0;
            previewSamples = 0;
        }
        if (!done) {
            if (!phrase.lastVoice && phrase.scanned >= rate) {
                const int trim = phrase.scanned - rate / 5;
                audio.erase(audio.begin(), audio.begin() + trim);
                phrase = {};
                continue;
            }
            if (!phrase.lastVoice || audio.size() < rendered + rate * 6 / 5) continue;
            int pending = 0;
            if (ioctl(STDIN_FILENO, FIONREAD, &pending) == 0 &&
                pending >= static_cast<int>(sizeof(block))) continue;
        }
        rendered = audio.size();
        std::string part;
        if (!transcribe(context.get(), argv[2], audio.data(), static_cast<int>(audio.size()), part)) return 5;
        if (!part.empty()) previewSamples = static_cast<int>(audio.size());
        emit(done ? 'F' : 'P', part);
        if (done) return 0;
    }
}
