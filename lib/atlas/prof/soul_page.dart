import 'package:flutter/material.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teachers.dart';

/// `SOUL.md`: how the user likes to be taught. They write it, and so does the
/// teacher, who reads it once when a session begins.
class SoulPage extends StatefulWidget {
  const new({super.key});

  @override
  State<SoulPage> createState() => _SoulPageState();
}

class _SoulPageState extends State<SoulPage> {
  final _text = TextEditingController();

  /// What the server has, to not write over what the teacher just added.
  String? _saved, _version;
  var _max = 3000;
  var _isBusy = false;
  String? _message;

  bool get _isChanged => _saved != null && _text.text.trim() != _saved;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _do(Future<dynamic> Function() ask, [String? done]) async {
    setState(() {
      _isBusy = true;
      _message = null;
    });
    try {
      final soul = await ask() as Map;
      if (!mounted) return;
      _saved = soul['texte'] as String;
      _version = soul['version'] as String;
      _max = soul['max'] as int;
      if (done == null) _text.text = _saved!;
      _message = done;
    } on ArdoiseException catch (e) {
      _message = e.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  bool get _isHere => !ArdoiseHall.instance.shares(.teacher);

  /// The one of this device, given as the server gives its own.
  Future<Map<String, Object>> _own([String? text]) async {
    final student = (await Teachers.ready)?.student;
    if (student == null) throw const ArdoiseException('Le prof n’est pas là');
    if (text != null && student.soul != _version) {
      throw const ArdoiseException(
        'Le prof vient d’y écrire : relis avant d’enregistrer.',
      );
    }
    try {
      if (text != null) student.writeSoul(text);
    } on BoardRefusal catch (e) {
      throw ArdoiseException(e.message);
    }
    return {
      'texte': student.soul,
      'version': student.soul,
      'max': Student.longestSoul,
    };
  }

  Future<void> _load() =>
      _do(() => _isHere ? _own() : ArdoiseHall.instance.call('/soul'));

  Future<void> _save() => _do(
    () => _isHere
        ? _own(_text.text)
        : ArdoiseHall.instance.call(
            '/soul',
            body: {'texte': _text.text, 'version': _version},
          ),
    'Enregistré. Le prof le lira à sa prochaine leçon.',
  );

  Future<void> _reload() async {
    if (_isChanged) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Relire SOUL.md ?'),
          content: const Text('Ce que tu viens d’écrire ici sera perdu.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Relire'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final length = _text.text.trim().length;
    final style = TextTheme.of(context).bodyMedium;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Comment j’aime avoir cours'),
        actions: [
          IconButton(
            tooltip: 'Relire',
            onPressed: _isBusy ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const .fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: .stretch,
              children: [
                Text(
                  'Le prof lit ce texte une fois, au début de chaque leçon. '
                  'Il y ajoute ce qui marche et ce qui te gêne.',
                  style: style,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: TextField(
                    controller: _text,
                    enabled: _saved != null,
                    expands: true,
                    maxLines: null,
                    textAlignVertical: .top,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(borderRadius: .circular(16)),
                      hintText: '## Fais\n- …\n\n## Évite\n- …',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      '$length / $_max',
                      style: length > _max
                          ? style?.copyWith(
                              color: ColorScheme.of(context).error,
                            )
                          : style,
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: Text(_message ?? '', style: style)),
                    FilledButton(
                      onPressed: _isBusy || !_isChanged || length > _max
                          ? null
                          : _save,
                      child: const Text('Enregistrer'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
