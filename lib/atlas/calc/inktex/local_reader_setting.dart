import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:saber/atlas/calc/inktex/local_reader.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/prefs.dart';

/// Turns reading on this device on or off: on, its files are fetched; off,
/// they're deleted.
class LocalReaderSetting extends StatefulWidget {
  const new({super.key});

  @override
  State<LocalReaderSetting> createState() => _LocalReaderSettingState();
}

class _LocalReaderSettingState extends State<LocalReaderSetting> {
  final _files = InkTexFiles.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_files.load());
  }

  void _turn(bool isOn) {
    stows.atlasLocalReader.value = isOn;
    unawaited(isOn ? _files.fetch() : _files.remove());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_files, stows.atlasLocalReader]),
    builder: (context, _) {
      final isOn = stows.atlasLocalReader.value;
      final progress = _files.progress;
      return SwitchListTile(
        contentPadding: const .symmetric(vertical: 4, horizontal: 16),
        secondary: const Icon(Icons.draw_outlined),
        title: const Text(
          'Lire les calculs sans internet',
          style: TextStyle(fontSize: 18),
        ),
        subtitle: Column(
          crossAxisAlignment: .start,
          spacing: 6,
          children: [
            Text(switch (_files) {
              _ when !isOn =>
                '${ArdoiseHall.instance.hasWholeServer ? 'Ton serveur les lit. ' : ''}'
                    'Allume pour télécharger InkTeX une fois (200 Mo)',
              InkTexFiles(isReady: true) =>
                'InkTeX est sur cet appareil. Éteins pour libérer 200 Mo',
              InkTexFiles(:final problem?) =>
                '$problem. Éteins puis rallume pour réessayer',
              _ when progress != null =>
                'Téléchargement d’InkTeX : ${(progress * 100).round()} %',
              _ when Platform.isAndroid =>
                'InkTeX se téléchargera en Wi-Fi, au prochain calcul. Éteins '
                    'puis rallume pour le prendre maintenant (200 Mo)',
              _ => 'InkTeX se téléchargera au prochain calcul',
            }, style: const TextStyle(fontSize: 13)),
            if (isOn && progress != null)
              LinearProgressIndicator(value: progress),
          ],
        ),
        value: isOn,
        onChanged: _turn,
      );
    },
  );
}
