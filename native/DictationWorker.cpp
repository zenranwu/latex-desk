// A private, per-recording worker. stdin = mono float32 PCM at 16 kHz;
// stdout = P (replace preview) or F (final), followed by UTF-8 and LF.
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

// Commit long utterances at a pause. For continuous speech pick the
// quietest boundary in the last few seconds instead of cutting on a clock.
int boundary(const std::vector<float> &audio) {
    const int end = std::min<int>(audio.size(), 26 * rate);
    if (end < 14 * rate) return 0;
    int quiet = 0, best = 0;
    float lowest = 1e6f;
    for (int i = 11 * rate; i + frame <= end; i += frame) {
        const float rms = energy(&audio[i], frame);
        if (rms < .0035f) quiet += frame; else quiet = 0;
        if (quiet >= rate / 2) return i - quiet / 2;
        if (i > 21 * rate && rms < lowest) { best = i; lowest = rms; }
    }
    return end >= 26 * rate ? best : 0;
}

void append(std::string &to, const std::string &part) {
    if (part.empty()) return;
    if (!to.empty() && (static_cast<unsigned char>(to.back()) < 128 ||
                        static_cast<unsigned char>(part.front()) < 128)) to += ' ';
    to += part;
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
    std::string committed;
    size_t rendered = 0;
    for (;;) {
        float block[1024];
        const auto count = std::fread(block, sizeof(float), 1024, stdin);
        if (std::ferror(stdin)) return 4;
        const bool done = std::feof(stdin);
        audio.insert(audio.end(), block, block + count);
        if (!done && audio.size() < rendered + rate * 6 / 5) continue;
        int pending = 0;
        if (!done && audio.size() < 26 * rate && ioctl(STDIN_FILENO, FIONREAD, &pending) == 0 &&
            pending >= static_cast<int>(sizeof(block))) continue;
        if (int split = boundary(audio)) {
            std::string part;
            if (!transcribe(context.get(), argv[2], audio.data(), split, part)) return 5;
            append(committed, part);
            audio.erase(audio.begin(), audio.begin() + split);
        }
        rendered = audio.size();
        std::string part;
        if (!transcribe(context.get(), argv[2], audio.data(), static_cast<int>(audio.size()), part)) return 5;
        std::string result = committed;
        append(result, part);
        std::printf("%c%s\n", done ? 'F' : 'P', result.c_str());
        std::fflush(stdout);
        if (done) return 0;
    }
}
