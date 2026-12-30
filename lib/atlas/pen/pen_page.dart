import 'dart:async';

import 'package:flutter/material.dart';
import 'package:saber/atlas/pen/pen_drawing.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/atlas/pen/pen_kind.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/components/settings/settings_switch.dart';
import 'package:saber/data/prefs.dart';

/// The pen: what is pressed on the real one lights up on the drawing, and the
/// user chooses what each button does.
class PenPage extends StatefulWidget {
  const new({super.key});

  @override
  State<PenPage> createState() => _PenPageState();
}

class _PenPageState extends State<PenPage> {
  /// How long a gesture stays lit.
  static const _glow = Duration(milliseconds: 900);

  final _pen = PenInputs.instance;
  StreamSubscription<PenInput>? _pressed;
  late final AppLifecycleListener _lifecycle;

  /// The one of this device.
  var _deviceKind = PenKind.other;
  PenKind get _kind =>
      PenKind.values.asNameMap()[stows.atlasPenKind.value] ?? _deviceKind;

  /// The gestures that just happened.
  final _gestures = <PenInput, Timer>{};
  PenInput? _last;
  double? _pressure;

  @override
  void initState() {
    super.initState();
    _pen
      ..listen()
      ..addListener(_changed);
    _pressed = _pen.pressed.listen(_onPressed);
    _lifecycle = AppLifecycleListener(onResume: _pen.reset);
    unawaited(_lookForKind());
  }

  @override
  void dispose() {
    _pen.removeListener(_changed);
    unawaited(_pressed?.cancel());
    _lifecycle.dispose();
    for (final timer in _gestures.values) {
      timer.cancel();
    }
    super.dispose();
  }

  Future<void> _lookForKind() async {
    final kind = await PenKind.ofThisDevice();
    if (mounted) setState(() => _deviceKind = kind);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _onPressed(PenInput input) => setState(() {
    _last = input;
    if (!input.isGesture) return;
    _gestures[input]?.cancel();
    _gestures[input] = Timer(_glow, () {
      if (mounted) setState(() => _gestures.remove(input));
    });
  });

  void _onPointer(PointerEvent event) {
    _pen.onPointer(event);
    if (event.kind != .stylus && event.kind != .invertedStylus) return;
    final isDown = event is PointerDownEvent || event is PointerMoveEvent;
    final range = event.pressureMax - event.pressureMin;
    final pressure = !isDown
        ? null
        : range <= 0
        ? 1.0
        : ((event.pressure - event.pressureMin) / range).clamp(0.0, 1.0);
    if (pressure != _pressure) setState(() => _pressure = pressure);
  }

  Set<PenInput> get _inputs => {
    for (final input in PenInput.values)
      if (_kind.inputs.contains(input) ||
          stows.atlasPenHeard.value.contains(input.name))
        input,
  };

  Set<PenInput> get _lit => {..._pen.down, ..._gestures.keys};

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Stylet')),
    body: Listener(
      behavior: .translucent,
      onPointerDown: _onPointer,
      onPointerMove: _onPointer,
      onPointerHover: _onPointer,
      onPointerUp: _onPointer,
      onPointerCancel: _onPointer,
      child: SettingsList(
        children: [
          _drawing(context),
          SettingsGroup(
            title: 'Ce que font ses boutons',
            note:
                'Un bouton agit tant que tu appuies. Un double tap change '
                'd’outil, et le suivant remet ton stylo.',
            children: [
              for (final input in _inputs) _row(context, input),
              ExpansionTile(
                leading: const SizedBox(
                  width: 38,
                  child: Icon(Icons.help_outline),
                ),
                shape: const Border(),
                title: const Text('Rien ne s’allume ?'),
                childrenPadding: const .fromLTRB(16, 0, 16, 16),
                expandedCrossAxisAlignment: .start,
                children: [Text(_kind.help)],
              ),
            ],
          ),
          SettingsGroup(
            title: 'Dessiner',
            children: [
              SettingsSwitch(
                title: 'Tenir pour une forme nette',
                subtitle: 'Dessine un rond, garde le stylet posé',
                icon: Icons.interests_outlined,
                pref: stows.atlasHoldToShape,
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _drawing(BuildContext context) => PaperCard(
    padding: const .fromLTRB(12, 12, 12, 16),
    child: Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 4),
            const Expanded(child: Text('Mon stylet')),
            PopupMenuButton<PenKind>(
              initialValue: _kind,
              onSelected: (kind) => setState(
                () => stows.atlasPenKind.value = kind == _deviceKind
                    ? ''
                    : kind.name,
              ),
              itemBuilder: (context) => [
                for (final kind in PenKind.values)
                  PopupMenuItem(value: kind, child: Text(kind.title)),
              ],
              child: Padding(
                padding: const .symmetric(horizontal: 4, vertical: 12),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    Text(_kind.title, style: TextTheme.of(context).titleSmall),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
          ],
        ),
        PenDrawing(
          body: _kind.body,
          inputs: _inputs,
          lit: _lit,
          pressure: _pressure,
        ),
        const SizedBox(height: 4),
        _said(context),
      ],
    ),
  );

  Widget _said(BuildContext context) {
    final style = TextTheme.of(context).bodyLarge;
    final lit = _lit;
    final pressure = _pressure;
    final (text, isRed) = switch ((lit.firstOrNull, pressure, _last)) {
      (final input?, _, _) => ('${input.title} : ça marche', true),
      (_, final pressure?, _) => (
        'Tu appuies à ${(pressure * 100).round()} %',
        false,
      ),
      (_, _, null) => (
        'Approche ton stylet de l’écran, et appuie sur ses boutons.',
        false,
      ),
      _ => ('Essaie les autres, ou choisis ce qu’ils font.', false),
    };
    return SizedBox(
      height: 56, // the page doesn't jump
      child: Center(
        child: Text(
          text,
          textAlign: .center,
          style: isRed
              ? style?.copyWith(color: PenDrawing.red, fontWeight: .w700)
              : style,
        ),
      ),
    );
  }

  Widget _row(BuildContext context, PenInput input) {
    final isLit = _lit.contains(input);
    final colors = ColorScheme.of(context);
    final action = stows.atlasPen[input]!;
    return ListTile(
      leading: CircleAvatar(
        radius: 19,
        backgroundColor: isLit ? PenDrawing.red : colors.primaryContainer,
        foregroundColor: isLit ? Colors.white : colors.onPrimaryContainer,
        child: Text(
          input.mark,
          style: const TextStyle(fontSize: 14, fontWeight: .w700),
        ),
      ),
      title: Text(input.title),
      trailing: DropdownButton<PenAction>(
        value: action.value,
        underline: const SizedBox.shrink(),
        onChanged: (chosen) => setState(() => action.value = chosen!),
        items: [
          for (final action in PenAction.of(input))
            DropdownMenuItem(value: action, child: Text(action.title)),
        ],
      ),
    );
  }
}
