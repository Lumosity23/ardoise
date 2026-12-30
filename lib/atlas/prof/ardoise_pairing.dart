import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:saber/atlas/atelier/scan.dart';
import 'package:saber/atlas/prof/ardoise_page.dart';

/// Authorises this device with a link from one that already is.
class ArdoisePairing extends StatefulWidget {
  const new({super.key, required this.server, required this.onLink});

  final Uri server;
  final ValueChanged<Uri> onLink;

  /// Where to go to use [pasted], a pairing link or just its code. Null if it's
  /// neither, so that a pasted link never opens another site.
  static Uri? pairingUrl(Uri server, String pasted) {
    final text = pasted.trim();
    final link = Uri.tryParse(text);
    if (link != null && link.hasScheme) {
      final isOurs = link.host == server.host && link.path == '/entrer';
      return isOurs && link.fragment.isNotEmpty
          ? server.replace(path: '/entrer', fragment: link.fragment)
          : null;
    }
    return RegExp(r'^[\w-]{4,}$').hasMatch(text)
        ? server.replace(path: '/entrer', fragment: text)
        : null;
  }

  @override
  State<ArdoisePairing> createState() => _ArdoisePairingState();
}

class _ArdoisePairingState extends State<ArdoisePairing> {
  final _link = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    try {
      final code = await QrScan.read();
      if (code == null || !mounted) return;
      _link.text = code;
      _submit();
    } on NoCamera {
      if (!mounted) return;
      setState(
        () => _error =
            'Autorise l’appareil photo dans les réglages de ton '
            'appareil, ou colle le lien',
      );
    } on PlatformException {
      if (!mounted) return;
      setState(() => _error = 'L’appareil photo ne s’ouvre pas');
    }
  }

  void _submit() {
    final url = ArdoisePairing.pairingUrl(widget.server, _link.text);
    setState(() => _error = url == null ? 'Ce n’est pas le bon lien' : null);
    if (url != null) widget.onLink(url);
  }

  @override
  Widget build(BuildContext context) {
    return ArdoiseMessage(
      icon: Icons.link,
      title: 'Autoriser cet appareil',
      text:
          'Le lien est sur ton ordinateur, ou sur un appareil déjà relié : '
          'Paramètres, puis « Ton atelier » ou « Ajouter un appareil ».',
      action: 'Autoriser',
      onPressed: _submit,
      field: Column(
        spacing: 16,
        children: [
          if (QrScan.isPossible)
            OutlinedButton.icon(
              onPressed: _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scanner le code'),
            ),
          TextField(
            controller: _link,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              hintText: 'https://…/entrer#…',
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    );
  }
}
