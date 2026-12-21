#!/usr/bin/env bash
# Build the file worker with Emscripten (tested with 7.0.5).
# --sources DIR assembles the corresponding sources for the web package.
set -euo pipefail
cd "$(dirname "$0")/.."
cache=${KALINKA_CODEC_CACHE:-"$PWD/build/codec-sources"}
mkdir -p "$cache"
cache=$(cd "$cache" && pwd)

fetch_archive() {
    local url=$1 digest=$2 name=${1##*/}
    if [[ ! -f "$cache/$name" ]]; then
        curl --retry 3 -fsSL "$url" -o "$cache/$name.part"
        echo "$digest  $cache/$name.part" | sha256sum -c -
        mv "$cache/$name.part" "$cache/$name"
    fi
    echo "$digest  $cache/$name" | sha256sum -c -
}

fetch_archive https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz \
    1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
fetch_archive https://deb.debian.org/debian/pool/main/libm/libmpc/libmpc_0.1~r495.orig.tar.gz \
    5182d7a30eec1b338cafc9c1706d663a6c8dc217b1d90187054512074f662202

if [[ ${1:-} == --sources ]]; then
    mkdir -p "$2/scripts"
    cp "$cache/ffmpeg-9.1.tar.xz" "$cache/libmpc_0.1~r495.orig.tar.gz" "$2/"
    cp scripts/{gen_file_wasm.sh,file_decoder.c} "$2/scripts/"
    exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
av="$work/ffmpeg-9.1"
mpc="$work/musepack_src_r495"
tar -C "$work" -xf "$cache/ffmpeg-9.1.tar.xz"
tar -C "$work" -xf "$cache/libmpc_0.1~r495.orig.tar.gz"
(
    cd "$av"
    emconfigure ./configure --prefix="$PWD/install" --enable-cross-compile --arch=wasm32 \
        --target-os=none --cc=emcc --cxx=em++ --ar=emar --ranlib=emranlib --nm=emnm \
        --disable-programs --disable-doc --disable-debug --disable-network --disable-asm \
        --disable-autodetect --disable-pthreads --disable-w32threads --disable-os2threads \
        --disable-avdevice --disable-swscale --enable-swresample --disable-avfilter \
        --disable-everything --enable-small --enable-static --disable-shared \
        --enable-decoder=aac,alac,flac,mp3float,mp2float,opus,vorbis \
        --enable-demuxer=mov,mp3,ogg,aac --enable-parser=aac,mpegaudio,flac,opus,vorbis \
        --extra-cflags="-O3 -DNDEBUG" --extra-ldflags="-O3"
    emmake make -j8
    for codec in AAC ALAC FLAC MP3FLOAT OPUS VORBIS; do
        grep -qx "#define CONFIG_${codec}_DECODER 1" config_components.h
    done
)
mkdir -p web/audio
cp "$av/COPYING.LGPLv2.1" web/audio/FFmpeg-LICENSE.txt
sed '1s/2005,/2005-2009,/' "$mpc/libmpcdec/COPYING" >web/audio/Musepack-LICENSE.txt
emcc scripts/file_decoder.c -I"$av" -I"$mpc/include" \
    "$mpc/libmpcdec/"{huffman,mpc_decoder,mpc_bits_reader,mpc_demux,requant,streaminfo,synth_filter}.c \
    "$mpc/common/crc32.c" "$av/libavformat/libavformat.a" "$av/libavcodec/libavcodec.a" \
    "$av/libswresample/libswresample.a" "$av/libavutil/libavutil.a" \
    -O3 -DNDEBUG --no-entry -sENVIRONMENT=worker -sFILESYSTEM=0 \
    -sMODULARIZE -sEXPORT_NAME=createFileDecoder -sASYNCIFY -sASYNCIFY_STACK_SIZE=131072 \
    -sEXPORTED_RUNTIME_METHODS=HEAPF32,ccall,UTF8ToString -sALLOW_MEMORY_GROWTH \
    -sMAXIMUM_MEMORY=134217728 -sSTACK_SIZE=1048576 -o web/audio/files.js
chmod 644 web/audio/files.{js,wasm}
