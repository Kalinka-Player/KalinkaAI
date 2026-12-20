import '../data_model/data_model.dart' show RendererInfo;

/// Friendly name, falling back to the id for a renderer that reported none.
/// The renderer this page itself hosts is simply "This browser" — the
/// UA-derived name it registers under is for everyone else's picker.
String rendererDisplayName(RendererInfo renderer, {bool isSelf = false}) {
  if (isSelf && renderer.kind == 'web') return 'This browser';
  return renderer.friendlyName.isEmpty
      ? renderer.rendererId
      : renderer.friendlyName;
}

/// What to say of a renderer while the card it plays through is gone; null
/// while the card is there, or the renderer does not say.
String? outputDeviceGoneText(RendererInfo renderer) =>
    renderer.outputDeviceMissing
    ? '${renderer.outputDevice!.label} disconnected'
    : null;

/// ALSA reports a poll failure when the output drops, but the error alone
/// cannot distinguish a disconnected device from other output faults.
String playbackFaultText(String? raw) {
  final message = raw?.trim() ?? '';
  return switch (message) {
    '' => 'This track couldn’t be played.',
    'Internal error: Poll error' || 'Poll error' => 'The audio device may be disconnected. Check its power and cable, then try again.',
    _ => message,
  };
}

/// Substitutes renderer names for ids in [text], given [namesById], taking the
/// log-style `renderer` label in front of an id with it.
///
/// The server names renderers by id, which is on no screen the user has seen.
/// An entry whose name is its own id — the picker's fallback for a renderer
/// that reported none — is left alone, label and all.
String nameRenderersIn(String text, Map<String, String> namesById) {
  var out = text;
  for (final MapEntry(key: id, value: name) in namesById.entries) {
    if (id.isEmpty || name.isEmpty || name == id || !out.contains(id)) continue;
    out = out.replaceAll('renderer $id', name).replaceAll(id, name);
  }
  return out;
}

/// What to tell the user when the server refuses to move playback to a
/// renderer, from the [status] it answered with and the [detail] it gave.
String rendererSwitchRefusal({
  required int? status,
  String? detail,
  String? rendererId,
  String? rendererName,
}) {
  // The picker shows a nameless renderer's id, so an id can arrive as the name.
  final named =
      rendererName != null &&
      rendererName.isNotEmpty &&
      rendererName != rendererId;
  final label = named ? rendererName : 'That output';
  // 409 here is a claimed renderer and nothing else, so the detail adds only
  // the id.
  if (status == 409) return '$label is playing through another Kalinka server';
  // The server separates reasons the statuses below cannot — an output merely
  // offline from one too old to be driven.
  if (detail != null && detail.isNotEmpty) {
    return nameRenderersIn(detail, {
      if (named && rendererId != null) rendererId: rendererName,
    });
  }
  return switch (status) {
    404 => '$label is no longer available',
    503 => '$label isn’t connected',
    504 => '$label didn’t respond',
    _ => 'Couldn’t switch output',
  };
}
