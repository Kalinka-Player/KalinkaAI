import 'package:web/web.dart' as web;

/// Read by web/index.html's bootstrap script before `_flutter.loader.load`
/// — keep the key in sync with the one there.
const _storageKey = 'kalinka.useWasm';

/// On unless set to '0'.
bool get useWasmPreference =>
    web.window.localStorage.getItem(_storageKey) != '0';

void setUseWasmPreference(bool value) {
  web.window.localStorage.setItem(_storageKey, value ? '1' : '0');
  web.window.location.reload();
}
