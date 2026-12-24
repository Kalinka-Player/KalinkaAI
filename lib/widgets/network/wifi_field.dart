import 'package:material_ui/material_ui.dart';

import '../../theme/field_decoration.dart';
import '../keyboard/app_keyboard_navigation.dart';

/// A Wi-Fi network's name or password as the streamer's setup asks for them;
/// a [password] can be shown while typed.
class WifiField extends StatefulWidget {
  final String label;
  final TextEditingController controller;
  final String? Function(String?) validate;
  final String fieldKey;
  final bool password;
  final bool enabled;

  const WifiField({
    super.key,
    required this.label,
    required this.controller,
    required this.validate,
    required this.fieldKey,
    this.password = false,
    this.enabled = true,
  });

  @override
  State<WifiField> createState() => _WifiFieldState();
}

class _WifiFieldState extends State<WifiField> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: AppKeyboardTextEntry(
      child: TextFormField(
        key: ValueKey(widget.fieldKey),
        controller: widget.controller,
        enabled: widget.enabled,
        style: kalinkaFieldText(),
        decoration: kalinkaFieldDecoration(hint: widget.label).copyWith(
          labelText: widget.label,
          suffixIcon: widget.password
              ? IconButton(
                  tooltip: _shown ? 'Hide password' : 'Show password',
                  onPressed: () => setState(() => _shown = !_shown),
                  icon: Icon(
                    _shown
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                )
              : null,
        ),
        obscureText: widget.password && !_shown,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.none,
        validator: widget.validate,
        autofillHints: widget.password ? const [AutofillHints.password] : null,
      ),
    ),
  );
}
