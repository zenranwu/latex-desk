#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
mkdir -p build/speech
cd build/speech

version=1.9.6
source_dir="whisper.cpp-$version"
model=ggml-large-v3-turbo-q5_0.bin
revision=5359861c739e955e79d9a303bcbc70fb988958b1
tmp="$(mktemp -d ./dictation-build.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT

# Interrupted or corrupt downloads must never become trusted cache entries.
fetch_verified() {
    local file="$1" url="$2" expected="$3" path="$1"
    if [[ ! -f "$file" ]]; then
        path="$tmp/$file"
        echo "Downloading $file"
        curl --fail --location --silent --show-error --retry 3 \
            --proto '=https' --proto-redir '=https' --output "$path" "$url"
    fi
    if [[ "$(shasum -a 256 "$path" | awk '{print $1}')" != "$expected" ]]; then
        echo "SHA-256 mismatch for $file. Check the cache in build/speech before retrying." >&2
        exit 1
    fi
    if [[ "$path" != "$file" ]]; then mv "$path" "$file"; fi
}

fetch_verified whisper.tar.gz \
    "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v$version" \
    7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
fetch_verified "$model" \
    "https://huggingface.co/ggerganov/whisper.cpp/resolve/$revision/$model" \
    394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2

cmake="$PWD/cmake-tool/cmake/data/bin/cmake"
if [[ ! -x "$cmake" ]]; then
    python3 -m pip install --no-cache-dir --disable-pip-version-check --no-input \
        --only-binary=:all: --target cmake-tool 'cmake==3.31.6'
fi
tar -xzf whisper.tar.gz

# Keep the checkout path out of assertion strings, including ggml's __FILE__.
export GIT_CEILING_DIRECTORIES="$(pwd -P)"
path_map="-ffile-prefix-map=\"$(pwd -P)=.\""
"$cmake" -S "$source_dir" -B obj -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
    "-DCMAKE_C_FLAGS=$path_map" "-DCMAKE_CXX_FLAGS=$path_map" \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_CCACHE=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF \
    -DGGML_BLAS=ON -DGGML_ACCELERATE=ON -DWHISPER_BUILD_TESTS=OFF \
    -DWHISPER_BUILD_IS_DEV=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_SERVER=OFF
"$cmake" --build obj --target whisper -j 5

ggml=obj/ggml/src
xcrun --sdk macosx clang++ -std=c++17 -O3 -DNDEBUG -arch arm64 -mmacosx-version-min=12.0 \
    "-ffile-prefix-map=$(pwd -P)=." -I"$source_dir/include" -I"$source_dir/ggml/include" \
    ../../native/DictationWorker.cpp obj/src/libwhisper.a "$ggml/libggml.a" \
    "$ggml/libggml-cpu.a" "$ggml/ggml-blas/libggml-blas.a" \
    "$ggml/ggml-metal/libggml-metal.a" "$ggml/libggml-base.a" -lm \
    -framework Accelerate -framework Foundation -framework Metal -framework MetalKit \
    -o "$tmp/DictationWorker"
if grep -aFq '/Users/' "$tmp/DictationWorker"; then
    echo "DictationWorker contains a local user path." >&2
    exit 1
fi
otool -L "$tmp/DictationWorker" | awk '
    NR > 1 && $1 !~ /^\/(System\/Library|usr\/lib)\// {
        print "Unexpected dependency in DictationWorker: " $1 > "/dev/stderr"
        exit 1
    }'
mv -f "$tmp/DictationWorker" DictationWorker
