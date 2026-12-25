/// What a release asks to be put in front of the listener.
class Announcement {
  /// Bold and code markers at most.
  final String text;

  /// Names where [link] leads; both null for one that leads nowhere.
  final String? action;

  /// An https page, or `kalinka:settings/<page>[/<module>]`.
  final String? link;

  const Announcement({required this.text, this.action, this.link});

  factory Announcement.fromJson(Map<String, dynamic> json) => Announcement(
    text: json['text'] as String,
    action: json['action'] as String?,
    link: json['link'] as String?,
  );
}

/// What has releases of its own, as `/server/release_notes` names it.
const releaseComponents = [
  'server',
  'renderer',
  'transcoder',
  'supervisor',
  'app',
];

/// One release and what it says of itself, as `/server/release_notes` lists it.
class ReleaseNote {
  /// One of [releaseComponents].
  final String component;
  final String version;
  final DateTime publishedAt;
  final Uri url;

  /// Markdown, empty for a release published without notes.
  final String notes;
  final Announcement? announcement;

  const ReleaseNote({
    required this.component,
    required this.version,
    required this.publishedAt,
    required this.url,
    required this.notes,
    this.announcement,
  });

  factory ReleaseNote.fromJson(Map<String, dynamic> json) => ReleaseNote(
    component: json['component'] as String,
    version: json['version'] as String,
    publishedAt: DateTime.parse(json['published_at'] as String),
    url: Uri.parse(json['url'] as String),
    notes: json['notes'] as String,
    announcement: switch (json['announcement']) {
      final Map<String, dynamic> announcement => Announcement.fromJson(
        announcement,
      ),
      _ => null,
    },
  );

  String get title => switch (component) {
    'server' => 'Server $version',
    'renderer' => 'Renderer $version',
    'transcoder' => 'Transcoder $version',
    'supervisor' => 'Supervisor $version',
    'app' => 'App $version',
    _ => '$component $version',
  };
}
