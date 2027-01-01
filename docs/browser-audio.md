# Browser playback and gapless transitions

## Playing files and live streams

Kalinka uses Web Audio for files. A worker fetches the source in chunks and
decodes a limited number of blocks ahead.
There is no 12 MiB cutoff. The renderer advertises the decoders it ships so
the browser's media element codec list doesn't exclude ALAC or Musepack.

| Source | Worker decoder |
| --- | --- |
| FLAC and WAV, including disc images | dr_flac and dr_wav |
| Musepack SV7 and SV8 | libmpcdec |
| MP4 and M4A with AAC, ALAC, FLAC or Opus | FFmpeg |
| MP3, AAC in ADTS, Ogg with Vorbis, Opus or FLAC | FFmpeg |

The file decoders for MP4, Musepack, MP3, AAC and Ogg support mono and
stereo. The Musepack reader requires a known length below 2 GiB.
Cross-origin files need a server that allows browser reads. A file that
cannot be read or decoded reports an error.

The worker reports the decoded rate and channel count, plus bit depth for
FLAC and WAV. The renderer sends these separately from the shared browser
output format. The signal path shows browser resampling when the two rates
differ, even when the streaming provider supplies no catalog format.

Only identified live streams use HTML Audio. The worker checks Kalinka
content URLs with HEAD before consuming any bytes of a live stream. It
recognises the server's `X-Kalinka-Live` header and common ICY headers.
Transitions involving live audio are outside the Web Audio schedule.

## VU meters and spectrum

When **This browser** plays a file or a continuous stream, the full-screen
Now Playing display can show meters on this or another connected device.
Tap the cover to change styles. The server asks the renderer for levels
while a display watches and requests the spectrum only for that style.
Live radio uses HTML Audio and reports metering as unavailable.

The renderer reads scheduled PCM before the volume control. Every 40 ms it
uses the playback clock and available output latency to select samples up to
50 ms ahead of what is heard. A separate worker measures stereo peak and RMS
in 10 ms windows. For the spectrum it mixes the channels to mono and runs a
Hann-windowed FFT every other window, reporting 31 third-octave bands. The
worker runs on plain HTTP and has no part in decoding or playing audio.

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

## DSD

The browser does not list DSD among what it plays. The server then sends DSD
tracks through its transcoder as PCM, which takes less traffic than
the original file. The rate, filter and level are in **Settings**, **Audio
output**, **Audio conversion**. Without a transcoder on the server a DSD track is
skipped with the reason.

The browser used to convert DSD itself. Settings chosen then stay in its storage,
and it reports them read-only so that the server can take them over.

A transcoded stream has no length and cannot be read in ranges. The file worker
reads it once from its start, and a seek has the server send a new one.

## Continuous server playback

A scheduling backend advertises `music_pcm = 2`. Level 1 supports continuous
PCM and FLAC. Level 2 adds Ogg Vorbis. For converted PCM, the worker
checks the epoch in the URL against the 32-byte KALPCM2 header, validates
absolute frame numbers with BigInt and batches whole records into blocks
of about 125 ms. For compressed playback, one FLAC or FFmpeg Vorbis decoder
reads to the end of the run. The Vorbis reader hands partial network reads
to FFmpeg so that playback can start with the first Ogg pages. The FLAC
worker reads metadata in full and supplies aligned partial cache reads.
This lets the first audio play even when silence compresses to fewer bytes
than a decoder cache and the producer is waiting for playout progress.
The browser keeps up to eight blocks and schedules
the first block 16 ms ahead on the Web Audio clock.
All three transports use one source token across logical track boundaries. Core
resolves the queue and selects the item using playout feedback. The browser
does not schedule an extra copy of the next item.

While playing, the engine reports the next frame due on the audio clock at
50 ms intervals. It subtracts output latency when available. The frame is
relative to the response. A seek disconnects scheduled nodes and aborts the
old fetch. The worker opens a fresh decoder and tags replies with the new
epoch. The backend ignores late replies, retaining the gain and clock when
the output stays compatible. A pending block has a 15 second timeout.
Pausing suspends that timeout. Older browsers keep their original format choices.

## Joining direct tracks

The renderer waits for two decoded blocks or the end of a shorter file
before starting a new Web Audio clock. It prepares the first queued successor. When the current track's
last buffer is scheduled, its end time becomes the start time for the next
track on the same Web Audio clock. A seek in the first file returns the
successor’s scheduled buffers to its pending queue in order. A prepared music
response permits a single GET, so the browser keeps its worker until Core
removes or replaces the source. The ended event advances the displayed
track and the server's queue. Playback can already be crossing the boundary by
the time the event reaches the UI. There is no crossfade or silence detection.
Removing or replacing a queued source cancels its scheduled nodes. A seek
discards both sets of buffers and starts again at the requested position.

The file worker reads 512 KiB pieces and keeps about 30 seconds of the
undecoded file ahead of the decoder, at most 32 MiB. It sizes this from the
file's average rate, or from the rate so far for a stream of unknown length. A
queued track starts reading ahead once the playing one has its 30 seconds. A
failed read-ahead is tried again while the pieces already held play, except in
a response that cannot be read in ranges. Each track also buffers up to eight
decoded blocks, including blocks already scheduled. A late queue entry, slow
decode or longer network stall can still cause an interruption. Any encoder padding left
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

The smoke test serves generated WAV files to Chromium on loopback, two of them
as WAV streams of unknown length, plus framed music PCM with a 64-bit origin.
It checks every sample, five contiguous sources, the total frame count,
live stream routing, malformed records and replacement of a blocked reader.
It checks pre-volume metering through joins, pause and seek, and verifies
stereo levels and spectrum calibration at 48, 96 and 192 kHz.
It verifies 25 seconds of buffered playback after a server failure.
It also seeks backward with a single-use successor already queued. When
the FLAC command-line encoder is available, the test holds a 17-second
silent stream after 517 bytes until the first decoded block arrives.
The optional KalinkaPlayer path adds a FLAC file with an unspecified sample
count and seven codec fixtures from the native renderer tests. It checks
the server's left, right and stereo speaker tests across host name and IP
address origins. Set `CHROME_EXECUTABLE` if Chromium is outside PATH.

With a built transcoder and the server Python environment in the player
checkout, the smoke test also drives the real control socket. Chromium reads
the C++ responses directly while a mono analysis job runs. The worker compares
both channels of PCM and FLAC with a conversion of the unsplit DSD fixture.
The Vorbis run is compared with a single Vorbis encode of that same fixture.
An offline Web Audio render checks the same samples after scheduling.
For a full application test, run `flutter build web` and pass the absolute
`build/web` directory as `KALINKA_BROWSER_BUILD` to the player’s `make e2e-test`.
The smoke test checks Web Audio scheduling. Hardware latency requires a
recording at the device.

The compiled worker modules are checked in. To regenerate them, activate the
Emscripten SDK and run the appropriate script.

```sh
scripts/gen_cue_wasm.sh
scripts/gen_file_wasm.sh
```

The file decoder build and Debian packaging
use checksum-verified FFmpeg and libmpcdec archives. Set `KALINKA_CODEC_CACHE`
to reuse the archives from another build. The Debian package includes their
source and build instructions under `audio/source/` and `audio/README.txt`.
