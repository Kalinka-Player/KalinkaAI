/// WebAssembly instructions required by the browser DSD converter.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

/// The smallest modules using what the converter needs: 128-bit SIMD and the
/// legacy exception-handling instructions it is built with.
const _simdProbe = [
  0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 96, 0, 1, 123, 3, 2, 1, 0, 10, 10, 1, //
  8, 0, 65, 0, 253, 15, 253, 98, 11,
];
const _exceptionsProbe = [
  0, 97, 115, 109, 1, 0, 0, 0, 1, 4, 1, 96, 0, 0, 3, 2, 1, 0, 13, 3, 1, 0, 0, //
  10, 9, 1, 7, 0, 6, 64, 7, 0, 11, 11,
];

final bool canConvertDsd = _probe();

bool _probe() {
  try {
    if (!globalContext.has('Worker') || !globalContext.has('WebAssembly')) {
      return false;
    }
    final wasm = globalContext['WebAssembly'] as JSObject;
    bool validates(List<int> module) => wasm
        .callMethod<JSBoolean>('validate'.toJS, Uint8List.fromList(module).toJS)
        .toDart;
    return validates(_simdProbe) && validates(_exceptionsProbe);
  } catch (_) {
    return false;
  }
}
