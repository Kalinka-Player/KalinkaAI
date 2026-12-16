/// What a streamer is called on the network, read from the supervisor's
/// setup status (`GET /v1/setup`), and where its player answers.
library;

/// The host name streamers start with; supervisors that predate renaming do
/// not report theirs.
const defaultHostName = 'kalinka';

const _defaultPlayerPort = 8000;

final _hostLabel = RegExp(r'^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$');
final _letter = RegExp(r'\p{L}', unicode: true);
final _asciiLetter = RegExp(r'[a-z]');
final _apostrophes = RegExp('[\'’]');
final _separators = RegExp(r'[^a-z0-9]+');
final _edgeHyphens = RegExp(r'^-+|-+$');

/// Whether [name] is one DNS label, the only host name the supervisor takes.
bool isValidHostName(String name) => _hostLabel.hasMatch(name);

/// The host name [serverName] suggests, as `kalinka-living-room` for "Living
/// Room", or null when it has a letter a host name cannot carry, such as a
/// Cyrillic one, or nothing a host name could be made of. It starts with
/// [defaultHostName] because a TV or speaker named for the same room often
/// has the bare name already.
String? suggestedHostName(String serverName) {
  final name = serverName.trim().toLowerCase().replaceAll(_apostrophes, '');
  for (final match in _letter.allMatches(name)) {
    if (!_asciiLetter.hasMatch(match[0]!)) return null;
  }
  var label = name.replaceAll(_separators, '-').replaceAll(_edgeHyphens, '');
  if (label.isEmpty) return null;
  if (label != defaultHostName && !label.startsWith('$defaultHostName-')) {
    label = '$defaultHostName-$label';
  }
  if (label.length > 63) {
    label = label.substring(0, 63).replaceAll(_edgeHyphens, '');
  }
  return isValidHostName(label) ? label : null;
}

/// The streamer's host name in [status], or [defaultHostName].
String hostNameOf(Map? status) => switch (status?['host_name']) {
  final String name when name.isNotEmpty => name,
  _ => defaultHostName,
};

/// The port the player is served on.
int playerPortOf(Map? status) =>
    (status?['setup'] as Map?)?['port'] as int? ?? _defaultPlayerPort;

/// The player at the streamer's `.local` name, which follows it from one
/// network to another.
Uri playerAddressByName(Map? status) => Uri(
  scheme: 'http',
  host: '${hostNameOf(status)}.local',
  port: playerPortOf(status),
);

/// The player at the address the streamer has now, or by name while it has none.
Uri playerAddress(Map? status) {
  final network = status?['network'] as Map?;
  final address = network?['address'];
  if (network?['connected'] == true &&
      address is String &&
      address.isNotEmpty) {
    return Uri(scheme: 'http', host: address, port: playerPortOf(status));
  }
  return playerAddressByName(status);
}
