/// Whether this build's Dart code was compiled to WebAssembly (dart2wasm)
/// rather than JavaScript (dart2js). In the current Flutter web build the two
/// compile targets are paired 1:1 with a renderer — dart2wasm always runs
/// with skwasm, dart2js with CanvasKit — so this one constant also tells us
/// the renderer that's active. `false` on every non-web platform.
const compiledToWasm = bool.fromEnvironment('dart.tool.dart2wasm');
