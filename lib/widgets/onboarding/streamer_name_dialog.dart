import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../theme/field_decoration.dart';
import '../../utils/click_cursor.dart';
import '../../utils/streamer_names.dart';
import '../failure_note.dart';
import '../kalinka_button.dart';
import '../kalinka_dialog.dart';
import '../keyboard/app_keyboard_navigation.dart';
import '../keyboard/keyboard_presentation_scope.dart';

/// Saves the names that changed, null for one left as it was, and answers a
/// message to show when that failed.
typedef SaveStreamerNames = Future<String?> Function({
  String? serverName,
  String? hostName,
});

/// Renames a streamer: the service name the app shows, and the host name it
/// answers to on the network. A changed service name offers the host name it
/// suggests, which is taken only when the user asks.
class StreamerNameDialog extends StatefulWidget {
  /// Null while the server cannot be renamed.
  final String? serverName;
  final String hostName;
  final bool hostNameEditable;
  final int port;
  final SaveStreamerNames save;

  const StreamerNameDialog({
    super.key,
    required this.serverName,
    required this.hostName,
    required this.hostNameEditable,
    required this.port,
    required this.save,
  });

  @override
  State<StreamerNameDialog> createState() => _StreamerNameDialogState();
}

class _StreamerNameDialogState extends State<StreamerNameDialog> {
  late final _server = TextEditingController(text: widget.serverName);
  late final _host = TextEditingController(text: widget.hostName);
  final _serverFocus = SettingsEditingFocusNode();
  final _hostFocus = SettingsEditingFocusNode();
  bool _saving = false;
  String? _error;

  String get _serverText => _server.text.trim();
  String get _hostText => _host.text.trim();
  bool get _serverChanged =>
      widget.serverName != null && _serverText != widget.serverName;
  bool get _hostChanged =>
      widget.hostNameEditable && _hostText != widget.hostName;
  bool get _serverValid => _serverText.isNotEmpty;
  bool get _hostValid => isValidHostName(_hostText);
  bool get _canSave =>
      !_saving &&
      (_serverChanged || _hostChanged) &&
      (!_serverChanged || _serverValid) &&
      (!_hostChanged || _hostValid);

  /// Offered only while the user has not touched the host name themselves.
  String? get _suggestion {
    if (!_serverChanged || !widget.hostNameEditable || _hostChanged) {
      return null;
    }
    final suggestion = suggestedHostName(_serverText);
    return suggestion == widget.hostName ? null : suggestion;
  }

  @override
  void dispose() {
    _server.dispose();
    _host.dispose();
    _serverFocus.dispose();
    _hostFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await widget.save(
      serverName: _serverChanged ? _serverText : null,
      hostName: _hostChanged ? _hostText : null,
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required FocusNode focus,
    required String fieldKey,
    required String hint,
    TextCapitalization capitalization = TextCapitalization.none,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: KalinkaTextStyles.trayRowLabel),
      const SizedBox(height: 8),
      AppKeyboardTextEntry(
        child: TextField(
          key: ValueKey(fieldKey),
          focusNode: focus,
          controller: controller,
          readOnly: _saving,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: capitalization,
          textInputAction: TextInputAction.done,
          style: kalinkaFieldText(),
          decoration: kalinkaFieldDecoration(hint: hint),
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _save(),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final hint = KalinkaTextStyles.trayRowSublabel;
    final suggestion = _suggestion;
    final host = _hostValid ? _hostText : widget.hostName;
    return KalinkaDialog(
      side: KalinkaDialogSide.browsing,
      icon: Icons.edit_outlined,
      iconGlyphColor: KalinkaColors.accentTint,
      iconBeside: true,
      title: 'Rename streamer',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.serverName != null) ...[
            _field(
              label: 'Service name',
              controller: _server,
              focus: _serverFocus,
              fieldKey: 'streamer-server-name',
              hint: 'Living Room',
              capitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 8),
            Text('How the Kalinka app shows this streamer.', style: hint),
            const SizedBox(height: 20),
          ],
          if (widget.hostNameEditable) ...[
            _field(
              label: 'Host name',
              controller: _host,
              focus: _hostFocus,
              fieldKey: 'streamer-host-name',
              hint: defaultHostName,
            ),
            const SizedBox(height: 8),
          ],
          if (widget.hostNameEditable && !_hostValid)
            Text(
              'Use letters, digits and hyphens, up to 63, with no spaces or dots.',
              style: hint.copyWith(color: KalinkaColors.textPrimary),
            )
          else
            Text(
              'How this streamer is seen on your network: http://$host.local:${widget.port}',
              style: hint,
            ),
          if (suggestion != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Change the host name to $suggestion as well?',
                    style: KalinkaTextStyles.trayRowLabel,
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const ValueKey('streamer-host-name-suggestion'),
                  style: TextButton.styleFrom(
                    enabledMouseCursor: clickCursor(interactive: true),
                  ),
                  onPressed: _saving
                      ? null
                      : () => setState(() => _host.text = suggestion),
                  child: const Text('Change'),
                ),
              ],
            ),
          ],
          if (_error case final message?) ...[
            const SizedBox(height: 12),
            Semantics(liveRegion: true, child: FailureNote(message: message)),
          ],
        ],
      ),
      actions: [
        KalinkaButton(
          label: 'Cancel',
          fullWidth: true,
          enabled: !_saving,
          variant: KalinkaButtonVariant.neutral,
          onTap: () => Navigator.pop(context),
        ),
        KalinkaButton(
          label: _saving ? 'Saving…' : 'Save',
          fullWidth: true,
          enabled: _canSave,
          onTap: _save,
        ),
      ],
    );
  }
}
