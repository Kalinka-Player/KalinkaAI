# Browser playback and gapless transitions

## Playing files and live streams

Kalinka uses Web Audio for files. Each track has its own worker, which fetches
the original file in chunks and decodes a limited number of blocks ahead.
There is no 12 MiB cutoff. The renderer advertises the decoders it ships so
the browser's media element codec list doesn't exclude ALAC or Musepack.

| Source | Worker decoder |
| --- | --- |
| FLAC and WAV, including disc images | dr_flac and dr_wav |
| Musepack SV7 and SV8 | libmpcdec |
| MP4 and M4A with AAC, ALAC, FLAC or Opus | FFmpeg |
| MP3, AAC in ADTS, Ogg with Vorbis, Opus or FLAC | FFmpeg |
| DSF and DFF | Kalinka's native DSD converter compiled to WebAssembly |

The file decoders for MP4, Musepack, MP3, AAC and Ogg support mono and
stereo. The Musepack reader requires a known length below 2 GiB.
Cross-origin files need a server that allows browser reads. A file that
cannot be read or decoded reports an error.

Only identified live streams use HTML Audio. The worker checks Kalinka
content URLs with HEAD before consuming any bytes of a live stream. It
recognises the server's `X-Kalinka-Live` header and common ICY headers.
Transitions involving live audio are outside the Web Audio schedule.

## Disc images

The browser advertises `frame_ranges` for FLAC and WAV. A compatible server
sends the disc URL and the first and exclusive last decoded sample frame.
For FLAC, the browser reads byte ranges of the original compressed file.
For a raw CD BIN the server supplies a WAV header for the disc's PCM.

The worker seeks to the first frame plus any resume offset before it returns
audio. It clips the final block to the exclusive end. Position, duration and
seek commands are relative to the selected track. The browser rejects an
invalid range to avoid playing the whole disc. A renderer without range
support can still receive a single-track WAV from the server.

## DSD conversion

Select **This browser**, open its gear and find **DSD** under **Audio output**.
Choose the rate, filter and level, then select **Apply**. The browser stores
these values locally for that site. They take effect on the next DSD track
or when you seek. A queued DSD track is prepared again with the new options.
Settings for a separate DAC renderer are independent.

* **DSD to PCM rate** defaults to 88.2 or 96 kHz. The source determines the
  rate family. Only rates the browser can buffer are offered.
* **DSD to PCM filter** defaults to Automatic. This selects 30 kHz for
  DSD64 and 50 kHz above DSD64. Fixed 30 kHz, 50 kHz and Wide are available.
  The output rate limits filter bandwidth. At 44.1 or 48 kHz all three
  fixed choices use the same filter. At 88.2 or 96 kHz the 50 kHz and
  Wide choices coincide.
* **DSD to PCM level** defaults to Safe (+2.8 dB). Choose 0 dB for more
  headroom. At +6 dB loud peaks can clip.

The converter uses the renderer's native filters, gain and 24-bit quantiser.
Its `kdsd_pcm` export supplies samples to the worker, which passes planar
floating-point buffers to Web Audio. The browser may resample the PCM for
its output. Web Audio has no native DSD or DoP output.

## Joining tracks

The renderer waits for two decoded blocks or the end of a shorter file
before starting a new Web Audio clock. It prepares the first queued successor. When the current track's
last buffer is scheduled, its end time becomes the start time for the next
track on the same Web Audio clock. The ended event advances the displayed
track and the server's queue. Playback can already be crossing the boundary by
the time the event reaches the UI. There is no crossfade or silence detection.
Removing or replacing a queued source cancels its scheduled nodes. A seek
discards both sets of buffers and starts again at the requested position.

The file worker reads 512 KiB windows. The DSD worker reads up to 1 MiB per
request after opening the header. Each track buffers up to eight decoded
blocks, including blocks already scheduled. A late queue entry, slow decode
or network stall can still cause an interruption. Any encoder padding left
by a decoder will be audible.

## Testing and rebuilding

Run these commands from the repository root after `flutter pub get`.

```sh
flutter test test/renderer_client_test.dart
flutter test --platform chrome test/html_audio_backend_test.dart
python3 test/gapless_smoke.py
python3 test/gapless_smoke.py /path/to/KalinkaPlayer
python3 test/web_deb_test.py
```

The smoke test serves generated WAV and DSF files to Chromium on loopback.
It checks every WAV sample, four contiguous tracks, the total frame count,
a DSD rate change on a queued track and live stream routing. The optional KalinkaPlayer path adds a FLAC file with an unspecified sample count and seven codec
fixtures from the native renderer tests and checks the server's left, right
and stereo speaker tests across host name and IP address origins. Set `CHROME_EXECUTABLE` if Chromium
is outside PATH.

The compiled worker modules are checked in. To regenerate them, activate the
Emscripten SDK and run the appropriate script.

```sh
scripts/gen_cue_wasm.sh
scripts/gen_file_wasm.sh
scripts/gen_dsd_wasm.sh /path/to/KalinkaPlayer
```

The DSD build requires the renderer exports `kdsd_open_config` and `kdsd_pcm`
in `src/browser/KalinkaDsdApi.cpp`. The file decoder build and Debian packaging
use checksum-verified FFmpeg and libmpcdec archives. Set `KALINKA_CODEC_CACHE`
to reuse the archives from another build. The Debian package includes their
source and build instructions under `audio/source/` and `audio/README.txt`.
