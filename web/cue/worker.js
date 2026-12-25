// Each worker owns one file. Both decoders read it through the same bounded
// run of pieces and return one planar Web Audio block per request.
class NetworkError extends Error {}
class LiveStream extends Error {}

const chunkBytes = 512 * 1024;
const aheadSeconds = 30, maxAheadBytes = 32 * 1024 * 1024;
const patienceMs = 15000, retryMs = 1000;
let url, size = Infinity, checkedLive;
// Consecutive pieces of the file: the one being decoded, the one before it for
// a decoder that steps back, and those read ahead.
let pieces = [], readAt = 0, aheadBytes = 0;
// At most one request runs at a time. A decoder waiting for data goes first.
let fetching, controller, waiting = false, retry, lost;
// Set by the page, which has the playing track read ahead before a queued one.
let mayReadAhead = false, filled = false;
let decoder, remaining, position, channels, blockFrames, sampleRate, frames, offset;
let fileFrames;
let failure, sequential, sequentialAt = 0, leftover;

function isLive(headers) {
  return headers.get('X-Kalinka-Live') === '1' ||
    ['icy-name', 'icy-metaint', 'icy-br'].some(name => headers.has(name));
}

async function request(options) {
  try {
    return await fetch(url, options);
  } catch (error) {
    // The server advertises its interface IP even when opened by hostname.
    // Restrict the retry to Kalinka-owned paths, including the speaker test.
    const local = /^\/(content|repackaged)\//.test(url.pathname) ||
      /^\/server\/tones\/(left|right|both)\.flac$/.test(url.pathname);
    if (!local || url.origin === location.origin) throw error;
    url = new URL(url.pathname + url.search, location.origin);
    return fetch(url, options);
  }
}

// Some hosts ignore Range or hide Content-Range from a cross-origin client.
// Keep the response open and consume it incrementally. Reopen for a rewind.
async function readSequential(at, signal) {
  if (at < sequentialAt) {
    await sequential.cancel();
    const reply = await request({signal});
    if (reply.status !== 200) throw new Error('Cannot reopen audio file');
    sequential = reply.body.getReader();
    sequentialAt = 0;
    leftover = null;
  }
  const buffer = new Uint8Array(Math.min(chunkBytes, size - at));
  let count = 0;
  const abort = () => sequential.cancel();
  signal.addEventListener('abort', abort, {once: true});
  try {
    while (count < buffer.length) {
      if (!leftover?.length) {
        const {value, done} = await sequential.read();
        if (done) {
          if (signal.aborted || sequentialAt < at ||
              (Number.isFinite(size) && sequentialAt !== size))
            throw new Error('Short audio file response');
          size = sequentialAt;
          break;
        }
        leftover = value;
      }
      const skip = sequentialAt < at;
      const n = Math.min(leftover.length, skip ? at - sequentialAt : buffer.length - count);
      if (!skip) {
        buffer.set(leftover.subarray(0, n), count);
        count += n;
      }
      sequentialAt += n;
      leftover = leftover.subarray(n);
    }
    return buffer.subarray(0, count);
  } finally {
    signal.removeEventListener('abort', abort);
  }
}

async function fetchWindow(at, controller) {
  const last = Math.min(at + chunkBytes, size) - 1;
  const {signal} = controller;
  try {
    if (!checkedLive && url.pathname.startsWith('/content/')) {
      // GET would consume the first bytes of a single-use Kalinka live stream.
      const head = await request({method: 'HEAD', signal});
      if (isLive(head.headers)) throw new LiveStream();
      checkedLive = true;
    }
    if (sequential) return await readSequential(at, signal);
    let response = await request({
      headers: {Range: 'bytes=' + at + '-' + last}, signal,
    });
    if (isLive(response.headers)) throw new LiveStream();
    if (!at && response.status === 206 && !response.headers.has('Content-Range')) {
      await response.body.cancel();
      response = await request({signal});
    }
    if (!at && response.status === 200) {
      const length = Number(response.headers.get('Content-Length'));
      if (length > 0 && !response.headers.has('Content-Encoding')) size = length;
      sequential = response.body.getReader();
      return await readSequential(0, signal);
    }
    const range = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(response.headers.get('Content-Range'));
    // A server can cap each range below our window size. The next read
    // resumes where this response ended, provided we made forward progress.
    if (response.status !== 206 || !range || Number(range[1]) !== at ||
        !Number.isSafeInteger(Number(range[3])) || Number(range[2]) < at ||
        Number(range[2]) > Math.min(last, Number(range[3]) - 1) ||
        (Number.isFinite(size) && Number(range[3]) !== size))
      throw new Error('Invalid byte range (HTTP ' + response.status + ')');
    size = Number(range[3]);
    const data = new Uint8Array(await response.arrayBuffer());
    if (data.length !== Number(range[2]) - at + 1) throw new Error('Short audio file read');
    return data;
  } catch (error) {
    controller.abort();
    if (error instanceof LiveStream) throw error;
    throw new NetworkError(String(error));
  }
}

function fetchPiece(at) {
  const own = controller = new AbortController();
  // An open response cannot be resumed, so it is only given up on once a
  // decoder waits for it. A range can simply be asked for again.
  const timeout = sequential ? undefined : setTimeout(() => own.abort(), patienceMs);
  return fetching = fetchWindow(at, own).then(data => {
    if (data.length) pieces.push({at, data});
  }).catch(error => {
    if (sequential) lost = error;
    throw error;
  }).finally(() => {
    clearTimeout(timeout);
    fetching = null;
  });
}

function heldTo() {
  const last = pieces.at(-1);
  return last ? last.at + last.data.length : readAt;
}

function readAhead() {
  if (!mayReadAhead || !aheadBytes || fetching || waiting || retry || lost) return;
  const at = heldTo();
  if (at >= size || at - readAt >= aheadBytes) {
    if (!filled) postMessage({filled: true});
    filled = true;
    return;
  }
  // What is held plays on meanwhile, so a failure here only delays the next try.
  fetchPiece(at).then(readAhead, () => {
    retry = setTimeout(() => {
      retry = null;
      readAhead();
    }, retryMs);
  });
}

async function waitFor(request) {
  const timeout = setTimeout(() => controller.abort(), patienceMs);
  try {
    await request;
  } finally {
    clearTimeout(timeout);
  }
}

async function pieceAt(at) {
  const held = () => pieces.find(piece => at >= piece.at && at < piece.at + piece.data.length);
  waiting = true;
  try {
    if (!held() && fetching) await waitFor(fetching).catch(() => {});
    if (!held() && at < size) {
      if (lost) throw lost;
      if (at !== heldTo()) pieces = [];
      await waitFor(fetchPiece(at));
    }
    return held();
  } finally {
    waiting = false;
  }
}

async function readRange(at, dest) {
  if (failure) return 0;
  let count = 0;
  try {
    while (count < dest.length && at < size) {
      const piece = await pieceAt(at);
      if (!piece) break;
      const part = piece.data.subarray(at - piece.at).subarray(0, dest.length - count);
      dest.set(part, count);
      count += part.length;
      at += part.length;
    }
    readAt = at;
    while (pieces.length > 2 && pieces[2].at <= at) pieces.shift();
    readAhead();
    return count;
  } catch (error) {
    failure = error;
    return 0;
  }
}

async function decode(name, ...args) {
  const result = await decoder.ccall(name, 'number', args.map(() => 'number'), args, {async: true});
  if (failure) throw failure;
  if (decoder._audio_error?.()) throw new Error(decoder.UTF8ToString(decoder._audio_error()));
  return result;
}

async function openTrack({uri, format, rate, start, end, offsetMs = 0}) {
  if (!Number.isSafeInteger(offsetMs) || offsetMs < 0) throw new Error('Invalid playback offset');
  url = new URL(uri);
  await pieceAt(0);
  const disc = format === 'audio/flac' || format === 'audio/wav';
  if (disc) {
    // A stream encoded as it is sent has no length, and is read to its end.
    const known = Number.isFinite(size);
    if (!known && (start != null || end != null)) throw new Error('Missing disc length');
    importScripts('decoder.js');
    decoder = await createCueDecoder({readRange});
    channels = await decode('cue_open', format === 'audio/flac', known ? size : Number.MAX_SAFE_INTEGER);
    if (channels !== 1 && channels !== 2) throw new Error('Cannot open the audio file');
    sampleRate = decoder._cue_rate();
    // A WAV header written before the end is known only holds a placeholder.
    const total = fileFrames = known || format === 'audio/flac' ? decoder._cue_length() : 0;
    if (end == null && start == null) {
      // FLAC permits a zero STREAMINFO sample count. Decode an ordinary
      // file to EOF, but never use a missing count to relax a disc boundary.
      start = 0;
      frames = total;
    } else {
      if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) ||
          start < 0 || start >= end || end > total || rate < 1 || rate !== sampleRate)
        throw new Error('Invalid track boundaries or sample rate');
      frames = end - start;
    }
    if (sampleRate <= 0) throw new Error('Invalid sample rate');
    offset = Math.min(Math.floor(offsetMs * sampleRate / 1000), frames || Infinity);
    remaining = frames ? frames - offset : Infinity;
    position = offset;
    if (remaining && start + offset && !await decode('cue_seek', start + offset))
      throw new Error('Cannot seek to the track');
  } else {
    if (start != null || end != null) throw new Error('Invalid disc format');
    importScripts('../audio/files.js');
    decoder = await createFileDecoder({
      readRange, locateFile: name => new URL('../audio/' + name, location.href).href,
    });
    const magic = pieces[0]?.data ?? [];
    const mpc = format === 'audio/x-musepack' || /\.mpc$/i.test(url.pathname) ||
      (magic[0] === 77 && magic[1] === 80 && [43, 67].includes(magic[2]));
    channels = await decode('audio_open', Number.isFinite(size) ? size : -1, mpc, offsetMs);
    if (channels !== 1 && channels !== 2) throw new Error('Cannot open the audio file');
    sampleRate = decoder._audio_rate();
    frames = fileFrames = decoder._audio_length();
    offset = decoder._audio_position();
  }
  blockFrames = Math.min(65536, Math.ceil(sampleRate / 4));
}

// The file's own average rate, or the one so far where its length is unknown.
function planReadAhead() {
  const known = Number.isFinite(size) && fileFrames > 0;
  const bytes = known ? size : readAt;
  const span = known ? fileFrames : remaining != null ? position : decoder._audio_position();
  aheadBytes = Math.min(maxAheadBytes, bytes / span * sampleRate * aheadSeconds);
  readAhead();
}

async function next() {
  let count, pointer, last;
  if (remaining != null) {
    const wanted = Math.min(blockFrames, remaining);
    if (Number.isFinite(remaining)) {
      count = wanted;
      pointer = count ? await decode('cue_read', count) : 0;
      if (count && !pointer) throw new Error('Disc ended before the track boundary');
    } else {
      count = await decode('cue_read_some', wanted);
      pointer = decoder._cue_samples();
    }
    position += count;
    remaining -= count;
    last = remaining === 0 || count < wanted;
    if (last) frames = position;
    if (!frames && !count) throw new Error('No audio samples');
  } else {
    count = await decode('audio_read', blockFrames);
    pointer = decoder._audio_samples();
    last = count < blockFrames;
    if (last) frames = decoder._audio_position();
  }
  if (!count) {
    postMessage({ended: true, frames});
    close();
    return;
  }
  planReadAhead();
  const data = decoder.HEAPF32;
  const planes = [];
  for (let ch = 0; ch < channels; ch++) {
    const samples = new Float32Array(count);
    for (let i = 0, j = pointer / 4 + ch; i < count; i++, j += channels) {
      samples[i] = data[j];
    }
    planes.push(samples);
  }
  postMessage({planes, sampleRate, frames, offset, last}, planes.map(p => p.buffer));
  if (last) close();
}

onmessage = async ({data}) => {
  if (data.type === 'readAhead') {
    mayReadAhead = true;
    readAhead();
    return;
  }
  try {
    if (data.type === 'open') await openTrack(data);
    await next();
  } catch (error) {
    if (error instanceof LiveStream) postMessage({live: url.href});
    else postMessage({error: String(error), network: error instanceof NetworkError});
    close();
  }
};
