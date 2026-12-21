// Converts a DSD file for Web Audio or Media Source Extensions with the renderer's own
// DSD converter, built to WebAssembly from the KalinkaPlayer renderer by
// scripts/gen_dsd_wasm.sh. The file is fetched here, in byte ranges.
//
// In:  {type: 'open', url}, once; then {type: 'next', id, from}: the next
//      media segment, starting again at PCM frame `from` unless it is null.
// Out: {type: 'opened', rate, channels, dsdRate, frames, init},
//      {type: 'segment', id, first, frames, bytes}, {type: 'end', id},
//      {type: 'failed', id, kind: 'network' | 'decode', message}.
// With pcm: true, open and each subsequent request return one planar
// float block following the cue worker's protocol instead of MP4.
importScripts('kalinka_dsd.js');

const CHUNK = 1 << 20;
const MAX_HEAD = 64 << 20;

class NetworkError extends Error {}

let dsd = null;
let queue = Promise.resolve();

class Conversion {
  constructor(module, url) {
    this.module = module;
    this.url = url;
    this.handle = 0;
    this.offset = 0;
    this.input = module._malloc(CHUNK);
  }

  async read(at, length) {
    const range = {headers: {Range: `bytes=${at}-${at + length - 1}`}};
    let reply;
    try {
      reply = await fetch(this.url, range);
    } catch (e) {
      reply = await this.throughPage(range, e);
    }
    if (reply.status === 416) return new Uint8Array(0);
    if (!reply.ok) throw new NetworkError(`the server answered ${reply.status}`);
    // A server that ignores the range sends the whole file, every read.
    if (reply.status === 200) {
      const size = Number(reply.headers.get('Content-Length'));
      if (at > 0 || !(size <= length)) {
        reply.body?.cancel();
        throw new NetworkError('the server does not send parts of the file');
      }
    }
    // Readable only where the server exposes it, as Kalinka's own does.
    const sent = /^bytes (\d+)-/.exec(reply.headers.get('Content-Range') ?? '');
    if (sent && Number(sent[1]) !== at) {
      throw new NetworkError('the server sent another range than asked');
    }
    const bytes = new Uint8Array(await reply.arrayBuffer());
    // One may send more than asked, which would not fit the converter's
    // buffer.
    return bytes.subarray(0, length);
  }

  // The server addresses content by the IP a renderer reached it on, which
  // is another origin than a page opened by name, and allows no cross-origin
  // reads: the server that serves this page serves the same path.
  async throughPage(range, error) {
    const url = new URL(this.url);
    if (url.origin === self.location.origin) throw new NetworkError(String(error));
    const own = new URL(url.pathname + url.search, self.location.origin).href;
    let reply;
    try {
      reply = await fetch(own, range);
    } catch (_) {
      throw new NetworkError(String(error));
    }
    // Anything but the part asked for, such as a page a web app answers
    // every path with, is not the file.
    if (reply.status !== 206) {
      reply.body?.cancel();
      throw new NetworkError(String(error));
    }
    this.url = own;
    return reply;
  }

  failure() {
    return this.module.UTF8ToString(this.module._kdsd_error());
  }

  check(ok) {
    if (!ok) throw new Error(this.failure() || 'DSD conversion failed');
  }

  copyOut(pointer) {
    const size = this.module._kdsd_size(this.handle);
    return this.module.HEAPU8.slice(pointer, pointer + size);
  }

  async open(pcm, offsetMs, settings) {
    const m = this.module;
    for (let want = 1 << 16; ; want *= 4) {
      const head = await this.read(0, want);
      const at = m._malloc(head.length);
      m.HEAPU8.set(head, at);
      this.handle = settings ? m.ccall('kdsd_open_config', 'number',
        ['number', 'number', 'string', 'string', 'string'],
        [at, head.length, settings['output.dsd_pcm_rate'], settings['output.dsd_filter'],
         settings['output.dsd_gain_db']]) : m._kdsd_open(at, head.length);
      m._free(at);
      if (this.handle) break;
      this.check(!this.failure());
      if (head.length < want || want >= MAX_HEAD) {
        throw new Error('the file ends before its audio starts');
      }
    }
    this.pcm = pcm;
    if (pcm) {
      this.sampleRate = m._kdsd_pcm_rate(this.handle);
      this.frames = m._kdsd_frames(this.handle);
      this.channels = m._kdsd_channels(this.handle);
      this.start = Math.min(this.frames, Math.floor(offsetMs * this.sampleRate / 1000));
      if (this.start === this.frames) {
        postMessage({ended: true});
        close();
        return;
      }
      this.seek(this.start);
      return this.next();
    }
    this.seek(0);
    const init = this.copyOut(m._kdsd_initialization(this.handle));
    postMessage({
      type: 'opened',
      rate: m._kdsd_pcm_rate(this.handle),
      channels: m._kdsd_channels(this.handle),
      dsdRate: m._kdsd_dsd_rate(this.handle),
      frames: m._kdsd_frames(this.handle),
      init: init.buffer,
    }, [init.buffer]);
  }

  seek(frame) {
    this.offset = this.module._kdsd_seek(this.handle, frame);
    this.check(this.offset >= 0);
  }

  sendPcm(pointer, first) {
    const m = this.module;
    const end = m._kdsd_position(this.handle);
    const length = end - first;
    const samples = new Int32Array(m.HEAPU8.buffer, pointer, length * this.channels);
    const planes = [];
    for (let ch = 0; ch < this.channels; ch++) {
      const plane = new Float32Array(length);
      for (let i = 0, j = ch; i < length; i++, j += this.channels) {
        plane[i] = samples[j] / 8388608;
      }
      planes.push(plane);
    }
    const last = end === this.frames;
    postMessage({planes, sampleRate: this.sampleRate, frames: this.frames,
                 offset: this.start, last}, planes.map(p => p.buffer));
    if (last) close();
  }

  async next(id, from) {
    const m = this.module;
    if (from !== null && from !== undefined) this.seek(from);
    for (;;) {
      const first = m._kdsd_position(this.handle);
      const pointer = this.pcm ? m._kdsd_pcm(this.handle) : m._kdsd_segment(this.handle);
      if (pointer) {
        if (this.pcm) return this.sendPcm(pointer, first);
        const bytes = this.copyOut(pointer);
        postMessage({
          type: 'segment',
          id,
          first,
          frames: m._kdsd_position(this.handle) - first,
          bytes: bytes.buffer,
        }, [bytes.buffer]);
        return;
      }
      this.check(!this.failure());
      if (m._kdsd_ended(this.handle)) {
        if (this.pcm) throw new Error('DSD file ended early');
        postMessage({type: 'end', id});
        return;
      }
      const bytes = await this.read(this.offset, CHUNK);
      if (!bytes.length) throw new Error('the file ends before its audio does');
      this.offset += bytes.length;
      m.HEAPU8.set(bytes, this.input);
      this.check(m._kdsd_feed(this.handle, this.input, bytes.length));
    }
  }
}

async function handle(message) {
  if (message.type === 'open') {
    dsd = new Conversion(await createKalinkaDsd(), message.url);
    await dsd.open(message.pcm, message.offsetMs, message.settings);
  } else {
    await dsd.next(message.id, message.from);
  }
}

onmessage = (event) => {
  const message = event.data;
  queue = queue.then(() => handle(message)).catch((e) => {
    if (message.pcm || dsd?.pcm) {
      postMessage({error: String(e), network: e instanceof NetworkError});
      close();
      return;
    }
    postMessage({
      type: 'failed',
      id: message.id ?? null,
      kind: e instanceof NetworkError ? 'network' : 'decode',
      message: e && e.message ? e.message : String(e),
    });
  });
};
