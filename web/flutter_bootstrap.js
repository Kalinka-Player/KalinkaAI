{{flutter_js}}
{{flutter_build_config}}

// The Debian package gives the app, renderer and assets a shared build URL.
const bundle = new URL("./", document.baseURI);
const useWasm = localStorage.getItem("kalinka.useWasm") !== "0";
_flutter.loader.load({
  config: {
    entrypointBaseUrl: bundle.href,
    assetBase: bundle.href,
    canvasKitBaseUrl: new URL("canvaskit/", bundle).href,
    wasmAllowList: { blink: true, webkit: true, gecko: true },
    ...(useWasm ? {} : { renderer: "canvaskit" }),
  },
});
