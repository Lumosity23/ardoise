import 'dart:io';

import 'package:flutter/services.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';

/// The pens that are known: what they have, and what to change in the settings
/// of the device when nothing happens.
enum PenKind {
  samsung(
    title: 'Samsung S Pen',
    brands: ['samsung'],
    inputs: [.button1],
    body: .flat,
    help:
        'Garde la pointe tout près de l’écran quand tu appuies : loin de '
        'l’écran, le bouton n’est pas envoyé à Ardoise.',
  ),
  onePlus(
    title: 'OnePlus Stylo, OPPO Pencil',
    brands: ['oneplus', 'oppo', 'realme'],
    inputs: [.doubleTap],
    body: .pencil,
    help:
        'Tape deux fois avec un doigt sur le bas du stylet, près de la '
        'pointe. Le double tap doit être allumé dans les réglages du stylet '
        'de la tablette.',
  ),
  xiaomi(
    title: 'Xiaomi, Redmi, POCO',
    brands: ['xiaomi', 'redmi', 'poco'],
    inputs: [.button1, .button2],
    body: .twoButtons,
    help:
        'Focus Pen Pro, sans bouton : dans les réglages de la tablette, '
        '« Stylet et clavier », puis « Stylet », puis « Actions », choisis une '
        'action pour le double appui et une autre pour le pincement.',
  ),
  huawei(
    title: 'Huawei M-Pencil',
    brands: ['huawei'],
    inputs: [.doubleTap],
    body: .pencil,
    help:
        'Dans les réglages de la tablette, « Fonctions d’accessibilité », '
        'puis « Stylet », puis « Double tap », enlève « Ouvrir le menu de '
        'raccourcis ».',
  ),
  honor(
    title: 'Honor Magic Pencil',
    brands: ['honor'],
    inputs: [.doubleTap],
    body: .pencil,
    help: 'Le double tap doit être allumé dans les réglages du stylet.',
  ),
  lenovo(
    title: 'Lenovo Tab Pen',
    brands: ['lenovo'],
    inputs: [.button1, .doubleTap],
    body: .flat,
    help:
        'Le double tap ne marche qu’avec certains modèles, comme le Tab Pen '
        'Plus ou le Precision Pen 3.',
  ),
  tablet(
    title: 'Tablette graphique',
    brands: [],
    inputs: [.button1, .button2],
    body: .grip,
    help:
        'Wacom, Huion, XP-Pen, UGEE… Si le logiciel de la marque donne déjà '
        'un rôle aux boutons, remets-les sur « clic droit » et « clic du '
        'milieu ».',
  ),
  other(
    title: 'Un autre stylet',
    brands: [],
    inputs: [.button1],
    body: .pencil,
    help:
        'Garde la pointe tout près de l’écran, et regarde s’il faut le '
        'connecter en Bluetooth. Beaucoup de stylets n’ont pas de bouton : '
        'ils écrivent quand même.',
  );

  new({
    required this.title,
    required this.brands,
    required this.inputs,
    required this.body,
    required this.help,
  });

  final String title;

  /// Who makes the devices that come with it, in lower case.
  final List<String> brands;

  /// What it surely has. Whatever else is pressed gets added.
  final List<PenInput> inputs;
  final PenBody body;
  final String help;

  static PenKind of(String brand) {
    final name = brand.toLowerCase();
    for (final kind in values) {
      if (kind.brands.any(name.contains)) return kind;
    }
    return other;
  }

  /// The one that goes with this device.
  static Future<PenKind> ofThisDevice() async {
    if (!Platform.isAndroid) return tablet;
    try {
      const app = MethodChannel('ardoise/app');
      return of(await app.invokeMethod<String>('marque') ?? '');
    } on PlatformException {
      return other;
    } on MissingPluginException {
      return other;
    }
  }
}

/// The shapes that are drawn.
enum PenBody { flat, pencil, twoButtons, grip }
