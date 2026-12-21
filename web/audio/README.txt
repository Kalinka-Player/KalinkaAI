Kalinka's browser file decoder uses FFmpeg 9.1 under the GNU Lesser General
Public License version 2.1 or later and libmpcdec r495 under the BSD license.
See FFmpeg-LICENSE.txt and Musepack-LICENSE.txt in this directory.

The Debian package serves the source and build instructions at these paths
relative to this file.

  source/ffmpeg-9.1.tar.xz
  source/libmpc_0.1~r495.orig.tar.gz
  source/scripts/gen_file_wasm.sh
  source/scripts/file_decoder.c

To rebuild, save these files with the same directory structure, change into
source, activate Emscripten 7.0.5 and run

  KALINKA_CODEC_CACHE="$PWD" bash scripts/gen_file_wasm.sh

The output in web/audio can replace files.js and files.wasm together.
