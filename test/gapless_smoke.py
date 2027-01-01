"""Run python3 test/gapless_smoke.py after flutter pub get.

Exercise the actual browser backend, worker scripts and WebAssembly without
a Kalinka server. Requires Chromium, optionally set CHROME_EXECUTABLE.
"""

from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
import os
from pathlib import Path
from queue import Queue
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import wave


# Longer than the worker's first read, which would tell it the length.
STREAM_FRAMES = 300001
# A minute at 176400 bytes a second, of which 30 seconds are read ahead.
AHEAD_FRAMES = 60 * 88200
AHEAD_BYTES = 30 * 176400


def wav(frames):
    output = io.BytesIO()
    with wave.open(output, "wb") as track:
        track.setparams((1, 2, 88200, 0, "NONE", ""))
        ramp = struct.pack("<65536H", *range(65536))
        track.writeframes((ramp * (frames // 65536 + 1))[: frames * 2])
    return output.getvalue()


def music_pcm():
    first = (1 << 42) + 81
    data = bytearray(struct.pack("<8sIHHQQ", b"KALPCM2", 88200, 1, 1, 9123456789, first))
    pcm = wav(STREAM_FRAMES)[44:]
    for at in range(0, STREAM_FRAMES, 4001):
        block = pcm[at * 2:(at + 4001) * 2]
        data.extend(struct.pack("<QII", first + at, len(block) // 2, len(block)))
        data.extend(block)
    data.extend(struct.pack("<QII", first + STREAM_FRAMES, 0, 0))
    return bytes(data)


def endless_wav(frames):
    """A WAV written as it is sent: neither its header nor the response says
    how long it is."""
    data = bytearray(wav(frames))
    data[4:8] = data[40:44] = b"\xff" * 4
    return bytes(data)


class FlakyFile:
    """Fails the first read past the start of a file, and every read once cut off."""

    def __init__(self):
        self.sent = self.refused = 0
        self.cut_off = False

    def refuses(self, first):
        refused = self.cut_off or (first > 0 and not self.refused)
        self.refused += refused
        return refused


# Observe real Web Audio starts without changing their timing. An ended-event
# handoff introduces a hole here even when both files are already in memory.
PAGE = b"""<!doctype html><script>
let live = 0;
const play = HTMLMediaElement.prototype.play;
HTMLMediaElement.prototype.play = function() {
  if (!this.src.endsWith('/content/live')) report('media element used for a file');
  live++;
  return play.apply(this, arguments);
};
// Delay the first track's second block past a single block's duration.
// The output clock should start with a reserve even on a cold worker.
const post = Worker.prototype.postMessage;
let firstDisc;
// The playing track has the network to itself until it has read ahead.
let checkingQueue = true;
const opened = [], readAhead = new Set();
Worker.prototype.postMessage = function(data, ...rest) {
  if (checkingQueue && data?.type === 'open') {
    opened.push(this);
    this.addEventListener('message', ({data}) => {
      if (data.filled || data.last || data.ended || data.live) readAhead.add(this);
    });
  }
  if (checkingQueue && data?.type === 'readAhead') {
    const playing = opened[opened.indexOf(this) - 1];
    // The app hears of the same message before the listener above does.
    setTimeout(() => {
      if (playing && !readAhead.has(playing)) error = 'a queued track read ahead first';
    });
  }
  if (data?.type === 'open' && data.start === 137) firstDisc = this;
  if (this === firstDisc && data === 'next') {
    firstDisc = null;
    setTimeout(() => post.call(this, data, ...rest), 480);
    return;
  }
  return post.call(this, data, ...rest);
};
const start = AudioBufferSourceNode.prototype.start;
const stopNode = AudioBufferSourceNode.prototype.stop;
const scheduled = new Map();
const discFrames = 156074, streamFrames = STREAM_FRAMES;
let origin, error;
AudioBufferSourceNode.prototype.start = function(when, offset) {
  origin ??= when;
  const frame = Math.round((when - origin) * this.context.sampleRate);
  if (offset || this.context.sampleRate !== 88200)
    error = 'wrong playback clock at ' + frame;
  scheduled.set(this, frame);
  start.apply(this, arguments);
};
AudioBufferSourceNode.prototype.stop = function() {
  scheduled.delete(this);
  if (!scheduled.size) origin = null;
  stopNode.apply(this, arguments);
};
function resetSchedule() {
  scheduled.clear();
  origin = null;
}
function checkSchedule(firstFrames = discFrames, firstOffset = 137, streams = 3) {
  let frames = 0;
  for (const [node, first] of scheduled) {
    if (frames !== first) return 'discontinuity at ' + frames;
    if (node.buffer.sampleRate !== 88200)
      return 'wrong source rate at ' + first;
    const samples = node.buffer.getChannelData(0);
    for (let i = 0; i < samples.length; ++i) {
      const at = frames + i;
      const source = at < firstFrames ? at + firstOffset : (at - firstFrames) % streamFrames;
      if (samples[i] !== (source << 16 >> 16) / 32768) return 'wrong sample at ' + at;
    }
    frames += samples.length;
  }
  if (frames !== firstFrames + streams * streamFrames)
    return 'wrong frame count ' + frames;
  return 'ok';
}
let album, vorbis;
function reference(frame, channel) {
  const at = 6 * frame + 3 * channel;
  return (album.getUint16(at, true) + album.getInt8(at + 2) * 65536) / 8388608;
}
function decode([path, expected]) {
  return new Promise((resolve, reject) => {
    const worker = new Worker('/cue/worker.js');
    let total = 0;
    const ogg = path.includes('.ogg?epoch=');
    const offline = path.startsWith('/album.') ?
      new OfflineAudioContext(2, expected, ogg ? 48000 : 176400) : null;
    const expectedSample = ogg ? (i, ch) => vorbis[ch][i] : reference;
    const unsplit = path.startsWith('/whole.ogg');
    if (unsplit) vorbis = [new Float32Array(expected), new Float32Array(expected)];
    const tone = path.startsWith('/server/tones/');
    const url = new URL(path, location);
    // As on a LAN, the renderer receives a URL with a different host name.
    // The first response has no CORS grant. Only Kalinka paths can retry.
    if (tone) url.hostname = 'localhost';
    const sound = [false, false];
    worker.onerror = reject;
    worker.onmessage = ({data}) => {
      if (data.error) return reject(path + ' ' + data.error);
      if (ogg && data.epoch !== url.searchParams.get('epoch')) return reject('lost Ogg epoch');
      if (data.planes) {
        if (unsplit) data.planes.forEach((p, ch) => vorbis[ch].set(p, total));
        if (offline) {
          if (data.planes.length !== 2 || data.sampleRate !== offline.sampleRate)
            return reject('wrong album format');
          const block = offline.createBufferSource();
          block.buffer = offline.createBuffer(2, data.planes[0].length, data.sampleRate);
          data.planes.forEach((plane, ch) => block.buffer.copyToChannel(plane, ch));
          block.connect(offline.destination);
          start.call(block, total / data.sampleRate);
          for (let i = 0; i < data.planes[0].length; ++i) {
            for (let ch = 0; ch < 2; ++ch) {
              if (data.planes[ch][i] !== expectedSample(total + i, ch))
                return reject('wrong album sample at frame ' + (total + i));
            }
          }
        }
        total += data.planes[0].length;
        data.planes.forEach((plane, ch) => {
          sound[ch] ||= plane.some(sample => Math.abs(sample) > 0.001);
        });
      }
      if (data.last || data.ended) {
        worker.terminate();
        if (total !== expected || !sound.some(Boolean))
          reject(path + ' frames ' + total);
        else if (tone && (sound[0] !== !path.endsWith('/right.flac') ||
                          sound[1] !== !path.endsWith('/left.flac')))
          reject(path + ' played on the wrong channel');
        else if (offline) offline.startRendering().then(rendered => {
          for (let ch = 0; ch < 2; ++ch) {
            const samples = rendered.getChannelData(ch);
            for (let i = 0; i < expected; ++i) {
              if (samples[i] !== expectedSample(i, ch))
                return reject('wrong rendered sample at frame ' + i);
            }
          }
          resolve();
        }, reject);
        else resolve();
      } else worker.postMessage({type:'next'});
    };
    worker.postMessage({type:'open', uri:url.href, music:!!offline || ogg, format:ogg ? 'audio/ogg' : path.includes('.pcm?') ?
      'application/vnd.kalinka.music-pcm' : url.pathname.endsWith('.flac') ? 'audio/flac' : ''});
  });
}
// Playback has to survive a failed read and then 25 seconds without a server.
async function checkReadAhead(path) {
  const worker = new Worker('/cue/worker.js');
  const ask = message => new Promise((resolve, reject) => {
    const late = setTimeout(() => reject(path + ' ran out of audio'), 5000);
    worker.onmessage = ({data}) => {
      clearTimeout(late);
      data.error ? reject(path + ' ' + data.error) : resolve(data.planes?.[0]);
    };
    worker.postMessage(message);
  });
  const server = async action => (await fetch(path + '/' + action)).json();
  let at = 0;
  const check = samples => {
    for (const sample of samples)
      if (sample !== (at++ << 16 >> 16) / 32768) throw path + ' wrong sample at ' + at;
  };
  check(await ask({type:'open', uri:new URL(path, location).href, format:'audio/wav'}));
  for (let i = 0; i < 7; ++i) check(await ask({type:'next'}));
  if ((await server('status')).sent > 512 * 1024) throw path + ' read ahead unasked';
  await ask({type:'readAhead'});
  const {sent, refused} = await server('cut-off');
  if (refused !== 1 || sent < AHEAD_BYTES || sent > AHEAD_BYTES + 1024 * 1024)
    throw path + ' read ' + sent + ' bytes ahead';
  while (at < 27 * 88200) check(await ask({type:'next'}));
  if ((await server('status')).refused > 5) throw path + ' kept asking the server';
  worker.terminate();
}
async function replaceBlockedReader() {
  const worker = new Worker('/cue/worker.js');
  const open = (name, epoch) => new Promise((resolve, reject) => {
    worker.onmessage = ({data}) => {
      if (data.epoch !== epoch) reject('stale reply from displaced generation');
      else resolve(data);
    };
    worker.onerror = reject;
    worker.postMessage({type: 'open', format: 'application/vnd.kalinka.music-pcm',
                        uri: new URL('/' + name + '.pcm?epoch=' + epoch, location).href});
  });
  try {
    const first = await open('blocked', '7');
    if (first.planes?.[0].length !== 4001) throw new Error('missing first record');
    worker.postMessage('next');
    const replacement = await open('stream', '9123456789');
    if (replacement.planes?.[0][1] !== 1 / 32768) throw new Error('wrong replacement');
    for (const [file, epoch] of [['stale', '8'], ['short', '9'], ['gap', '10']]) {
      if (!(await open(file, epoch)).error) throw new Error('accepted ' + file);
    }
  } finally {
    worker.terminate();
  }
}
async function checkMeter() {
  const worker = new Worker('/cue/meter.js');
  const ask = blocks => new Promise((resolve, reject) => {
    worker.onerror = reject;
    worker.onmessage = ({data}) => resolve(data);
    worker.postMessage(blocks);
  });
  try {
    for (const rate of [48000, 96000, 192000]) {
      const tone = (hz, peak) => Float32Array.from({length: rate / 5},
        (_, i) => peak * Math.sin(2 * Math.PI * hz * i / rate));
      const left = tone(1000, 0.5), right = tone(2000, 0.25);
      const part = (from, to) => ({rate, spectrum: true,
        left: left.slice(from, to), right: right.slice(from, to)});
      if ((await ask([part(0, 17)])).length) throw Error('Premature level window');
      const [levels] = await ask([part(17, 4013), part(4013)]);
      if (levels.windowUs !== 10000 || levels.peak.length !== 40 ||
          levels.spectrum.length !== 20 * 31) throw Error('Lost meter samples');
      for (let i = 0; i < 40; i++) {
        const peak = i % 2 ? 0.25 : 0.5;
        if (levels.peak[i] !== peak || Math.abs(levels.rms[i] - peak / Math.SQRT2) > 1e-6)
          throw Error('Wrong stereo levels at ' + rate);
      }
      // In the mono mix the two tones are at -12 and -18 dBFS.
      const bands = levels.spectrum.slice(-31);
      if (bands[17] !== 24 || bands[20] !== 36 || Math.min(...bands) !== 24)
        throw Error('Wrong spectrum at ' + rate + ': ' + bands);
      const [silent] = await ask([{rate, spectrum: true, reset: true,
        left, right: left.map(v => -v)}]);
      if (silent.spectrum.some(v => v !== 255)) throw Error('Stale spectrum or wrong mono mix');
    }
    const left = new Float32Array(480), right = new Float32Array(480);
    left[0] = NaN;
    right[0] = Infinity;
    const [clean] = await ask([{rate: 48000, spectrum: true, left, right}]);
    if (clean.peak.some(v => v !== 0) || clean.rms.some(v => v !== 0) ||
        clean.spectrum.some(v => v !== 255)) throw Error('Invalid PCM reached the meter');
  } finally {
    worker.terminate();
  }
}
async function incrementalFlac() {
  const worker = new Worker('/cue/worker.js');
  const url = new URL('/silent.flac?epoch=19', location);
  try {
    await new Promise((resolve, reject) => {
      let total = 0;
      worker.onerror = reject;
      worker.onmessage = async ({data}) => {
        if (data.error) return reject(data.error);
        if (data.planes) {
          if (!total) await fetch('/release', {method:'POST'});
          if (data.planes.some(p => p.some(sample => sample !== 0))) return reject('noise');
          total += data.planes[0].length;
        }
        if (data.last || data.ended) {
          if (total !== 17 * 44100) return reject('silent FLAC lost samples');
          resolve();
        } else worker.postMessage('next');
      };
      worker.postMessage({type:'open', uri:url.href, format:'audio/flac', music:true});
    });
  } finally {
    worker.terminate();
  }
}
async function report(failure) {
  checkingQueue = false;
  if (!failure) {
    try {
      await checkReadAhead('/ahead.wav');
      const schedule = checkSchedule();
      if (schedule !== 'ok') throw new Error(schedule);
      await checkMeter();
      await probeMeter();
      await probeSeek();
      const resumed = checkSchedule(160000, 0, 1);
      if (resumed !== 'ok') throw new Error('after direct seek: ' + resumed);
      if (SILENT_FLAC) await incrementalFlac();
      await replaceBlockedReader();
      const files = FIXTURES;
      if (files['/album.flac?epoch=2'])
        album = new DataView(await (await fetch('/album.raw')).arrayBuffer());
      for (const file of Object.entries(files)) {
        await decode(file);
        if (file[0].startsWith('/album.')) await fetch('/consumed', {method:'POST', body:''});
      }
    } catch (e) { failure = String(e); }
  }
  if (live !== 1) error ||= 'expected one HTML Audio live stream';
  fetch('/result', {method:'POST', body:failure || error || 'ok'});
}
window.onerror = message => report(message);
</script><script src="/app.js"></script>"""


def run(tmp, player, resources):
    producer_process = None
    fixtures = {
        "click.mpc": 2717,
        "ladder.mpc": 264600,
        "aac/tones.m4a": 55125,
        "aac/ramp-alac.m4a": 55125,
        "aac/ramp-alac-24.m4a": 9600,
        "ladder.mp3": 132300,
        "ladder.ogg": 132300,
    }
    if not player:
        fixtures = {}
    chrome = os.getenv("CHROME_EXECUTABLE") or next(
        shutil.which(name)
        for name in ("chromium", "chromium-browser", "google-chrome")
        if shutil.which(name)
    )
    app = tmp / "app.js"
    subprocess.run(
        ["dart", "compile", "js", "-o", app, "test/gapless_smoke.dart"], check=True
    )
    files = {
        "/app.js": app.read_bytes(),
        "/disc.wav": wav(160000),
        "/stream.wav": endless_wav(STREAM_FRAMES),
        "/ahead.wav": wav(AHEAD_FRAMES),
        "/stream.pcm?epoch=9123456789": music_pcm(),
    }
    flaky = FlakyFile()
    files["/once.pcm?epoch=9123456789"] = files["/stream.pcm?epoch=9123456789"]
    flac = shutil.which("flac")
    if flac:
        files["/silent.flac?epoch=19"] = subprocess.run(
            [flac, "--silent", "--no-padding", "--no-seektable", "--force-raw-format",
             "--channels=2", "--bps=16", "--sample-rate=44100", "--sign=signed",
             "--endian=little", "-c", "-"],
            check=True, input=bytes(17 * 44100 * 4), stdout=subprocess.PIPE,
        ).stdout
    ready = threading.Event()
    released = threading.Event()
    record = bytearray(files["/stream.pcm?epoch=9123456789"][:32 + 16 + 4001 * 2])
    struct.pack_into("<I", record, 8, 16000)
    struct.pack_into("<Q", record, 16, 7)
    files["/blocked.pcm?epoch=7"] = files["/stale.pcm?epoch=8"] = bytes(record)
    struct.pack_into("<Q", record, 16, 9)
    files["/short.pcm?epoch=9"] = record[:-1]
    struct.pack_into("<Q", record, 16, 10)
    record[32] += 1
    files["/gap.pcm?epoch=10"] = record
    files["/content/live"] = files["/disc.wav"]
    if player:
        producer = player / "benchmarks/continuous_album.py"
        if producer.exists() and (player / "packages/kalinka-transcoder/build/kalinka-transcoder").exists():
            env = dict(os.environ, PYTHONPATH=os.pathsep.join(
                str(src) for src in (player / "packages").glob("*/src")
            ))
            python = player / ".venv/bin/python"
            control, child = socket.socketpair()
            with child:
                producer_process = resources.enter_context(subprocess.Popen(
                    [python if python.exists() else sys.executable, producer, tmp, str(child.fileno())],
                    env=env, pass_fds=(child.fileno(),),
                ))
            resources.enter_context(control)
            control.settimeout(15)
            replies = resources.enter_context(control.makefile("rb"))
            assert replies.read(5) == b"ready"
            fixtures["/album.pcm?epoch=1"] = fixtures["/album.flac?epoch=2"] = 88200
            files["/album.raw"] = (tmp / "album.raw").read_bytes()
            if (tmp / "whole.ogg").exists():
                files["/whole.ogg?epoch=4"] = (tmp / "whole.ogg").read_bytes()
                fixtures["/whole.ogg?epoch=4"] = fixtures["/album.ogg?epoch=3"] = 24000
        folder = player / "packages/kalinka-renderer/tests/data"
        for name in fixtures:
            if name.startswith(("/album.", "/whole.")):
                continue
            files["/" + name] = (folder / name).read_bytes()
        # FLAC permits an unspecified total sample count in STREAMINFO.
        unknown = bytearray((folder / "ladder.flac").read_bytes())
        assert unknown[:4] == b"fLaC"
        unknown[21] &= 0xF0
        unknown[22:26] = bytes(4)
        files["/unknown.flac"] = unknown
        # And as a transcoder sends it, without the response's length either.
        files["/stream.flac"] = unknown
        fixtures["unknown.flac"] = fixtures["stream.flac"] = 132300
        tones = player / "packages/kalinka-server/src/kalinka_server/assets/tones"
        for name in ("left", "right", "both"):
            path = f"/server/tones/{name}.flac"
            files[path] = (tones / f"{name}.flac").read_bytes()
            fixtures[path] = 144000
    page = PAGE.replace(b"SILENT_FLAC", b"true" if flac else b"false")
    page = page.replace(b"FIXTURES", json.dumps(fixtures).encode())
    page = page.replace(b"STREAM_FRAMES", str(STREAM_FRAMES).encode())
    files["/"] = page.replace(b"AHEAD_BYTES", str(AHEAD_BYTES).encode())
    for subdir in ("cue", "audio"):
        for file in Path("web", subdir).glob("*.*"):
            files["/" + file.relative_to("web").as_posix()] = file.read_bytes()
    results = Queue()

    class Handler(BaseHTTPRequestHandler):
        def do_HEAD(self):
            if self.path != "/content/live":
                return self.send_error(404)
            self.send_response(200)
            self.send_header("X-Kalinka-Live", "1")
            self.end_headers()

        def do_GET(self):
            if producer_process and self.path in fixtures and self.path.startswith("/album."):
                control.sendall(bytes([int(self.path.split("epoch=")[1])]))
                location = replies.readline(512).strip().decode()
                if not location.startswith("http://127.0.0.1:"):
                    return self.send_error(500)
                self.send_response(302)
                self.send_header("Location", location)
                self.end_headers()
                return
            if self.path.startswith("/once.pcm"):
                data = files.pop(self.path, None)
                if data is None:
                    return self.send_error(409)
            elif self.path.startswith("/ahead.wav/"):
                flaky.cut_off |= self.path.endswith("/cut-off")
                data = json.dumps(vars(flaky)).encode()
            else:
                data = files.get(self.path)
            if data is None:
                return self.send_error(404)
            blocked = self.path.startswith("/blocked.")
            endless = blocked or self.path.startswith(("/stream.", "/album."))
            asked = "" if endless else self.headers.get("Range", "")
            part = re.fullmatch(r"bytes=(\d+)-(\d+)", asked)
            first, last = map(int, part.groups()) if part else (0, 0)
            if self.path == "/ahead.wav" and flaky.refuses(first):
                return self.send_error(503)
            self.send_response(206 if part else 200)
            if part:
                # A storage backend can provide less than the requested window.
                if self.path == "/disc.wav":
                    last = min(last, first + 65535)
                last = min(last, len(data) - 1)
                self.send_header("Content-Range", f"bytes {first}-{last}/{len(data)}")
                data = data[first : last + 1]
            mime = {".wasm": "application/wasm", ".js": "text/javascript"}
            content_type = mime.get(Path(self.path).suffix, "text/html")
            if self.path == "/content/live":
                content_type = "audio/wav"
            self.send_header("Content-Type", content_type)
            if not endless:
                self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.path.startswith("/silent.flac"):
                self.wfile.write(data[:517])
                if not ready.wait(timeout=4):
                    return
                data = data[517:]
            self.wfile.write(data)
            if self.path == "/ahead.wav":
                flaky.sent += len(data)
            if blocked:
                self.connection.settimeout(5)
                try:
                    if self.connection.recv(1) == b"":
                        released.set()
                except ConnectionResetError:
                    released.set()

        def do_POST(self):
            if self.path == "/release":
                ready.set()
                self.send_response(204)
                self.end_headers()
                return
            if producer_process and self.path == "/consumed":
                control.sendall(b"!")
                self.send_response(204)
                self.end_headers()
                return
            result = self.rfile.read(int(self.headers["Content-Length"])).decode()
            self.send_response(204)
            self.end_headers()
            results.put(result)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        with subprocess.Popen(
            [
                chrome,
                "--headless",
                "--disable-extensions",
                "--disable-background-networking",
                "--no-first-run",
                "--mute-audio",
                "--autoplay-policy=no-user-gesture-required",
                f"--user-data-dir={tmp / 'profile'}",
                f"http://127.0.0.1:{server.server_port}/",
            ],
        ) as browser:
            try:
                result = results.get(timeout=40)
                if result != "ok":
                    raise AssertionError(result)
                if not released.wait(timeout=3):
                    raise AssertionError("Displaced HTTP reader still connected")
                if producer_process and producer_process.wait(timeout=10):
                    raise AssertionError("Continuous playback failed")
                print(
                    "Contiguous files and streams of unknown length, live routing, "
                    f"metering, read-ahead and {len(fixtures)} codec fixtures passed"
                )
            finally:
                # Let Chromium flush its temporary profile before cleanup.
                browser.terminate()
                try:
                    browser.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    browser.kill()
                    browser.wait()
                server.shutdown()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work, ExitStack() as resources:
        run(Path(work), Path(sys.argv[1]) if len(sys.argv) > 1 else None, resources)
