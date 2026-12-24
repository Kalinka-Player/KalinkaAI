import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../utils/streamer_finder.dart';

/// Where to go once the streamer leaves its setup hotspot for [ssid]. It
/// stands in for progress the page can no longer see: the hotspot closes a
/// few seconds after the join is accepted, and a phone's captive-portal
/// window with it.
class HotspotHandoffCard extends StatelessWidget {
  final String ssid;

  /// The player's address for a browser to open; the native app finds the
  /// streamer again by discovery instead.
  final Uri? player;

  /// Looks for the streamer on [ssid] and opens its player there; the card
  /// says how far it has got. Without one, the card only says where to go.
  final StreamerFinder? finder;

  const HotspotHandoffCard({
    super.key,
    required this.ssid,
    required this.player,
    this.finder,
  });

  @override
  Widget build(BuildContext context) {
    final address = player == null ? null : _origin(player!);
    final finder = this.finder;
    final body = KalinkaTextStyles.trayRowSublabel.copyWith(
      fontSize: 16,
      height: 1.5,
      color: KalinkaColors.textPrimary,
    );
    final hint = body.copyWith(color: KalinkaColors.textSecondary);
    final addressStyle = KalinkaFonts.mono(
      fontSize: 18,
      fontWeight: FontWeight.w600,
      color: KalinkaColors.textPrimary,
    );
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: KalinkaColors.surfaceRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: KalinkaColors.borderDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your streamer is joining $ssid',
            style: KalinkaTextStyles.trayRowLabel,
          ),
          const SizedBox(height: 4),
          Text('This setup network closes in a few seconds.', style: hint),
          const SizedBox(height: 16),
          Text('1 · Reconnect this device to $ssid.', style: body),
          const SizedBox(height: 8),
          if (address == null)
            Text(
              '2 · Return to discovery: the app finds your streamer there.',
              style: body,
            )
          else if (finder != null) ...[
            Text(
              '2 · Keep this page open: it finds your streamer and opens it. If the page closes, open this address in your browser:',
              style: body,
            ),
            const SizedBox(height: 4),
            SelectableText(address, style: addressStyle),
            const SizedBox(height: 16),
            ListenableBuilder(
              listenable: finder,
              builder: (context, _) => _FinderProgress(
                finder: finder,
                ssid: ssid,
                body: body,
                hint: hint,
              ),
            ),
          ] else ...[
            Text('2 · Open the player at', style: body),
            const SizedBox(height: 4),
            SelectableText(address, style: addressStyle),
          ],
          const SizedBox(height: 8),
          Text(
            'If the streamer cannot join, this setup network comes back for another try.',
            style: hint,
          ),
        ],
      ),
    );
  }
}

/// How far the finder has got, as one line that changes: waiting for the
/// hotspot to close, looking, then where it found the streamer.
class _FinderProgress extends StatelessWidget {
  final StreamerFinder finder;
  final String ssid;
  final TextStyle body, hint;

  const _FinderProgress({
    required this.finder,
    required this.ssid,
    required this.body,
    required this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final wanted = finder.wanted, found = finder.found;
    final (Widget icon, String status, String? detail) = switch ((
      wanted,
      found,
    )) {
      (final wanted?, final found?) => (
        const Icon(
          Icons.check_circle_rounded,
          size: 20,
          color: KalinkaColors.accentTint,
        ),
        'Found your streamer at ${_origin(found)}. Opening it…',
        found.host == wanted.host
            ? null
            : 'Another device on $ssid already uses ${wanted.host}, so your streamer took ${found.host}.',
      ),
      (final wanted?, null) => (
        const _Spinner(),
        'Looking for your streamer at ${wanted.host}…',
        finder.slow
            ? 'Still looking. Check that this device is back on $ssid. Some browsers cannot open .local addresses, as on Android 11 and older: there, open the Kalinka app instead, which finds the streamer by itself.'
            : null,
      ),
      _ => (const _Spinner(), 'Waiting for the setup network to close…', null),
    };
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox.square(dimension: 20, child: Center(child: icon)),
              const SizedBox(width: 12),
              Expanded(child: Text(status, style: body)),
            ],
          ),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 32),
              child: Text(detail, style: hint),
            ),
          ],
        ],
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 16,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      color: KalinkaColors.accentTint,
    ),
  );
}

/// [player] without the path or query a person need not type.
String _origin(Uri player) =>
    Uri(scheme: player.scheme, host: player.host, port: player.port).toString();
