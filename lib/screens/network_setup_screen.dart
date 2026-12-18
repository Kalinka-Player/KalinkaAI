import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/network_setup_api.dart';
import '../providers/networked_boxes_provider.dart';
import '../providers/provisioning_controller.dart';
import '../utils/streamer_finder.dart';
import '../utils/streamer_names.dart';
import '../widgets/onboarding/hotspot_setup_guide.dart';
import '../widgets/onboarding/onboarding_step_scaffold.dart';
import '../widgets/onboarding/step_network.dart';

/// The same network setup UI is hosted by the captive portal and the native app.
class NetworkSetupScreen extends ConsumerStatefulWidget {
  final Uri endpoint;
  final bool hotspot;
  final VoidCallback? onReturnToDiscovery;
  const NetworkSetupScreen({
    super.key,
    required this.endpoint,
    this.hotspot = false,
    this.onReturnToDiscovery,
  });

  @override
  ConsumerState<NetworkSetupScreen> createState() => _NetworkSetupScreenState();
}

class _NetworkSetupScreenState extends ConsumerState<NetworkSetupScreen> {
  Map<String, dynamic>? _status;
  bool _submitted = false;
  bool _busy = false;
  // Only a browser page follows the player; the native app returns to discovery.
  final StreamerFinder? _finder = kIsWeb
      ? StreamerFinder(
          open: (player) => launchUrl(player, webOnlyWindowName: '_self'),
        )
      : null;
  bool get _needsActivation =>
      widget.hotspot && kIsWeb && Uri.base.host != hotspotAddress;
  bool get _connected => (_status?['network'] as Map?)?['connected'] == true;
  String? get _serverId => _status?['server_id'] as String?;
  bool get _showHotspotGuide =>
      widget.hotspot && (_needsActivation || _status == null);

  Uri _player(Uri address) {
    final id = _serverId;
    return address.replace(
      queryParameters: id == null ? null : {networkedQuery: id},
    );
  }

  @override
  void initState() {
    super.initState();
    _finder?.addListener(_showFinder);
  }

  void _showFinder() => setState(() {});

  @override
  void dispose() {
    _finder?.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    if (_needsActivation) {
      await launchUrl(
        Uri.http(hotspotAddress, '/activate'),
        webOnlyWindowName: '_self',
      );
      return;
    }
    final player = playerAddress(_status);
    if (kIsWeb) {
      await launchUrl(
        _finder?.found ?? _player(player),
        webOnlyWindowName: '_self',
      );
    } else if (_connected) {
      Navigator.of(context).pop(
        ProvisionedEndpoint('Kalinka', player.host, player.port, _serverId),
      );
    } else {
      (widget.onReturnToDiscovery ?? () => Navigator.of(context).pop())();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: OnboardingStepScaffold(
      stepNumber: 1,
      stepCount: 1,
      stepLabels: const ['NETWORK'],
      title: 'Connect your streamer',
      subtitle: _showHotspotGuide
          ? 'Connect your phone or computer to the streamer’s temporary Wi-Fi network.'
          : 'Keep your existing wired or Wi-Fi connection, or choose another network.',
      onBack: Navigator.of(context).canPop()
          ? () => Navigator.of(context).pop()
          : null,
      onNext: _continue,
      nextEnabled:
          _needsActivation ||
          (_connected && !_busy) ||
          (_submitted &&
              !_connected &&
              (_finder == null || _finder.found != null)),
      nextLabel: _needsActivation
          ? 'Open activation page'
          : _submitted && !_connected
          ? (kIsWeb ? 'Open player' : 'Return to discovery')
          : _submitted && _connected
          ? (kIsWeb ? 'Open player' : 'Continue')
          : 'Keep this connection',
      children: [
        if (_showHotspotGuide) const HotspotSetupGuide(),
        if (!_needsActivation)
          NetworkSetupPanel(
            endpoint: widget.endpoint,
            finder: _finder,
            onBusy: (busy) {
              if (mounted) setState(() => _busy = busy);
            },
            onLost: () {
              if (!_connected) {
                _finder?.find(
                  _player(playerAddressByName(_status)),
                  serverId: _serverId,
                );
              }
            },
            onStatus: (status) {
              if (mounted) {
                setState(() {
                  _status = status;
                  _submitted = status['submitted'] == true;
                });
                if (!_submitted) _finder?.stop();
                // Setup skips Network for this box once the app finds it
                // again on the home network.
                if (_submitted) {
                  ref.read(networkedBoxesProvider.notifier).add(_serverId);
                }
              }
            },
          ),
      ],
    ),
  );
}
