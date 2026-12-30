import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/atelier/host/atelier_host.dart';
import 'package:saber/atlas/atelier/host/note_vault.dart';
import 'package:saber/atlas/files/note_bin.dart';
import 'package:saber/atlas/files/note_identity.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/atlas/sync/http_sync_transport.dart';
import 'package:saber/atlas/sync/note_sync.dart';
import 'package:saber/atlas/sync/sync_state.dart';
import 'package:saber/atlas/sync/sync_transport.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';

/// What the user is told about the synchronisation.
@immutable
class AtlasSyncStatus {
  const new(this.message, {this.isError = false, this.isRunning = false});

  final String message;
  final bool isError;
  final bool isRunning;
}

/// Keeps the notes of this device and those of the server in step.
///
/// It never blocks writing: the editor does not know it exists, apart from
/// saying which notes are open. A note that is open is left alone (the editor
/// would overwrite what was received), and gets its turn once closed. When the
/// server cannot be reached the journal simply waits.
class AtlasSyncService {
  new _();

  static final instance = AtlasSyncService._();
  static final log = Logger('AtlasSyncService');

  static const _afterSaveDelay = Duration(seconds: 8);
  static const _everyMinutes = 5;

  /// Going back and forth between two apps isn't worth an exchange each time.
  static const _backAgainAfter = Duration(seconds: 30);

  final status = ValueNotifier(const AtlasSyncStatus('Pas encore synchronisé'));

  final _open = <Object, String Function()>{};
  final _pending = <String>{};
  Timer? _afterSave, _periodic;
  AppLifecycleListener? _lifecycle;
  DateTime? _lastAll;
  Future<void> _queue = Future.value();

  /// The next [syncAll], as long as it hasn't started.
  Future<void>? _nextAll;

  // --- what the editor tells us -------------------------------------------

  void editorOpened(Object editor, String Function() path) =>
      _open[editor] = path;

  /// Without a [path], nothing was read or written.
  void editorClosed(Object editor, [String? path]) {
    _open.remove(editor);
    if (path != null) scheduleSync(path);
  }

  bool _isOpen(String path) => _open.values.any((open) => open() == path);

  /// Called after each save of a note: sends it a few seconds later, once the
  /// writing has paused.
  void scheduleSync(String path) {
    if (!isLoggedIn) return;
    _pending.add(path);
    _afterSave?.cancel();
    _afterSave = Timer(_afterSaveDelay, () {
      final paths = _pending.toList();
      _pending.clear();
      for (final path in paths) {
        unawaited(syncNote(path));
      }
    });
  }

  // --- account ------------------------------------------------------------

  /// Whether the notes are exchanged: through the board's server, which this
  /// device is already allowed to use, or with an account of its own.
  bool get isLoggedIn =>
      transportOverride != null ||
      _hasAccount ||
      _isWithServer ||
      _vault != null;

  static bool get _isWithServer =>
      ArdoiseHall.instance.isPaired && ArdoiseHall.instance.shares(.notes);

  /// Where this computer keeps the notes of all the devices, if they share them.
  static NoteVault? get _vault =>
      AtelierHost.instance.shares(.notes) ? AtelierHost.instance.vault : null;

  bool get _hasAccount =>
      stows.atlasServerUrl.value.isNotEmpty &&
      stows.atlasRefreshToken.value.isNotEmpty;

  AtlasSession _session() => AtlasSession(
    baseUrl: stows.atlasServerUrl.value,
    accessToken: stows.atlasAccessToken.value,
    refreshToken: stows.atlasRefreshToken.value,
    onTokens: (access, refresh) async {
      stows.atlasAccessToken.value = access;
      stows.atlasRefreshToken.value = refresh;
    },
  );

  Future<void> requestLoginLink(String serverUrl, String email) =>
      AtlasLogin(http.Client()).requestLink(_clean(serverUrl), email.trim());

  Future<void> login(String serverUrl, String linkOrToken) async {
    final session = await AtlasLogin(http.Client())
        .verify(_clean(serverUrl), linkOrToken);
    stows.atlasServerUrl.value = session.baseUrl;
    stows.atlasAccessToken.value = session.accessToken!;
    stows.atlasRefreshToken.value = session.refreshToken!;
    start();
    unawaited(syncAll());
  }

  void logout() {
    stows.atlasAccessToken.value = '';
    stows.atlasRefreshToken.value = '';
    _periodic?.cancel();
    status.value = const AtlasSyncStatus('Déconnecté');
  }

  /// Does [change], after which the server is another one or none, once nothing
  /// is being exchanged. What was known of the notes over there is forgotten:
  /// the next exchange compares everything again.
  Future<void> forgetServer(Future<void> Function() change) async {
    _periodic?.cancel();
    _afterSave?.cancel();
    _pending.clear();
    final forgets = _queue.then((_) async {
      final known = (await _states()).directory;
      if (known.existsSync()) await known.delete(recursive: true);
      await change();
    });
    _queue = forgets.catchError((Object e, StackTrace st) {
      log.severe('The server was not changed', e, st);
    });
    await forgets;
    _lastAll = null;
    status.value = const AtlasSyncStatus('Pas encore synchronisé');
    if (_lifecycle != null) start();
  }

  static String _clean(String url) =>
      url.trim().replaceFirst(RegExp(r'/+$'), '');

  var _wasLoggedIn = false;
  void _onHall() {
    if (isLoggedIn != _wasLoggedIn) start();
  }

  /// The app is on the screen again: what the server got meanwhile is fetched
  /// at once, because a phone stops the timer of an app that isn't seen.
  void _onShow() {
    final last = _lastAll;
    if (!isLoggedIn || status.value.isRunning) return;
    if (last != null && clock().difference(last) < _backAgainAfter) return;
    unawaited(syncAll());
  }

  /// Starts the periodic exchange; safe to call several times.
  void start() {
    _periodic?.cancel();
    FileManager.onNoteDeleted = _onNoteDeleted;
    ArdoiseHall.instance
      ..removeListener(_onHall)
      ..addListener(_onHall);
    _wasLoggedIn = isLoggedIn;
    _lifecycle ??= AppLifecycleListener(onShow: _onShow);
    if (!isLoggedIn) return;
    _periodic = Timer.periodic(
      const Duration(minutes: _everyMinutes),
      (_) => unawaited(syncAll()),
    );
    unawaited(syncAll());
  }

  // --- exchanges ----------------------------------------------------------

  /// Every note on this device, then the notes only the server has.
  Future<void> syncAll() => _nextAll ??= _enqueue(() async {
    _nextAll = null;
    final transport = _transport();
    if (transport == null) return;
    _lastAll = clock();
    await _run(() async {
      await _sendGone(transport);
      final remote = await transport.listNotes();
      final local = <String, String>{}, refused = <String, String>{};
      // A note the server refuses must not hold back the others.
      Future<void> attempt(String name, Future<void> Function() sync) async {
        try {
          await sync();
        } on SyncException catch (error) {
          if (!_isAboutOneNote(error)) rethrow;
          log.warning('$name refused: $error');
          refused[name] = error.message;
        }
      }

      for (final path in await _allNotePaths()) {
        final id = await _idOf(path);
        if (id == null) continue;
        local[id] = path;
        await attempt(p.basename(path), () => _syncNote(transport, path));
      }
      for (final entry in remote.entries) {
        if (local.containsKey(entry.key)) continue;
        if (entry.value['deleted']?.value == true) continue;
        // The whiteboard of another device: each one has its own, and this
        // one would hide it, then receive it again and again.
        if (Editor.isReservedPath(_pathIn(entry.value))) continue;
        // deleted here while the others were being exchanged
        if ((await _states()).loadDeleted().containsKey(entry.key)) continue;
        await attempt(
          '${entry.value['title']?.value ?? 'Note'}',
          () => _createFromServer(transport, entry.key, entry.value),
        );
      }
      if (refused.isEmpty) return;
      final MapEntry(key: name, value: why) = refused.entries.first;
      throw SyncException(
        refused.length == 1
            ? '« $name » n’est pas sauvegardée ($why)'
            : '${refused.length} notes ne sont pas sauvegardées, dont '
                  '« $name » ($why)',
        statusCode: 422,
      );
    });
  });

  static bool _isAboutOneNote(SyncException error) =>
      const {400, 403, 404, 409, 413, 422}.contains(error.statusCode);

  Future<void> syncNote(String path) => _enqueue(() async {
    final transport = _transport();
    if (transport == null) return;
    await _run(() async {
      await _sendGone(transport);
      await _syncNote(transport, path);
    });
  });

  Future<void> _enqueue(Future<void> Function() job) {
    return _queue = _queue.then((_) => job()).catchError((Object error) {
      log.warning('Synchronisation interrupted: $error');
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    status.value = const AtlasSyncStatus('Synchronisation…', isRunning: true);
    try {
      await job();
      final now = DateTime.now();
      status.value = AtlasSyncStatus(
        'Synchronisé à ${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}',
      );
    } on SyncException catch (error) {
      // Not an error for the writer: the journal waits for the next time.
      status.value = AtlasSyncStatus(switch (error.statusCode) {
        null => 'Hors ligne, les notes attendent',
        // the board's server says what to do
        422 when !_hasAccount => error.message,
        _ => 'Le serveur a refusé : ${error.message}',
      }, isError: true);
      // the user may have changed what is shared
      if (error.statusCode == 422 && ArdoiseHall.instance.isOnComputer) {
        unawaited(ArdoiseHall.instance.refresh());
      }
    } catch (error, stackTrace) {
      log.severe('Synchronisation failed', error, stackTrace);
      status.value = const AtlasSyncStatus(
        'Échec de la synchronisation',
        isError: true,
      );
    }
  }

  /// Tests talk to a fake server and keep their state in a temporary folder.
  @visibleForTesting
  SyncTransport? transportOverride;
  @visibleForTesting
  Directory? stateDirectoryOverride;
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// What a test left unfinished never ends: its time has stopped.
  @visibleForTesting
  void forgetQueue() {
    _queue = Future.value();
    _nextAll = null;
  }

  SyncTransport? _transport() =>
      transportOverride ??
      (_hasAccount
          ? HttpSyncTransport(session: _session())
          : _isWithServer
          ? HttpSyncTransport.through(ArdoiseHall.instance.exchange)
          // this computer keeps the notes of all the devices, its own too
          : switch (_vault) {
              final vault? => HttpSyncTransport.through(vault.exchange),
              null => null,
            });

  Future<NoteSync> _engine(SyncTransport transport) async =>
      NoteSync(transport: transport, states: await _states());

  Future<SyncStateStore> _states() async => SyncStateStore(
    stateDirectoryOverride ??
        Directory(
          p.join((await getApplicationSupportDirectory()).path, 'atlas_sync'),
        ),
  );

  // --- deletions ----------------------------------------------------------

  /// The user deletes the note in this [file], which is still there.
  Future<void> _onNoteDeleted(String file) async {
    final path = p.withoutExtension(file);
    final id = file.endsWith(Editor.extension) ? await _idIn(path) : null;
    final states = await _states();
    await NoteBin.instance.keep(
      file,
      noteId: id,
      isSent: id != null && states.load(id).file == _stampOf(path),
    );
    if (id == null) return;
    states
      ..saveRestored(states.loadRestored()..remove(id))
      ..saveDeleted(
        states.loadDeleted()..[id] = DateTime.now().millisecondsSinceEpoch,
      );
    if (isLoggedIn) unawaited(syncAll());
  }

  /// The id of the note at [path], as it is written in its file.
  Future<String?> _idIn(String path) async {
    if (_ids[path] case (:final stamp, :final id)
        when stamp == _stampOf(path)) {
      return id;
    }
    final file = FileManager.getFile(path + Editor.extension);
    try {
      final note = NoteFile.headIn(file) ?? await file.readAsBytes();
      return NoteFile.read(note)['nid'] as String?;
    } catch (error) {
      log.warning('Deleted a note that cannot be read: $error');
      return null;
    }
  }

  /// Tells the server which notes were deleted here, and which came back.
  Future<void> _sendGone(SyncTransport transport) async {
    final states = await _states();
    final engine = await _engine(transport);
    // A note the server refuses must not hold back the others.
    Future<bool> attempt(String id, Future<void> Function() send) async {
      try {
        await send();
        return true;
      } on SyncException catch (error) {
        if (!_isAboutOneNote(error)) rethrow;
        log.warning('$id refused: $error');
        return false;
      }
    }

    for (final MapEntry(key: id, value: time) in states.loadDeleted().entries) {
      if (!await attempt(id, () => engine.markDeleted(id, time))) continue;
      final kept = await NoteBin.instance.last(id);
      var isSent = kept?.isSent ?? false;
      if (kept != null && !isSent) {
        await attempt(id, () async => isSent = await _sendLast(engine, kept));
      }
      // it may be back already
      if (states.loadDeleted()[id] != time) continue;
      if (kept != null) {
        await NoteBin.instance.markSent(
          kept,
          isSent: isSent,
          sync: states.load(id).toJson(),
        );
      }
      if (states.loadDeleted()[id] != time) continue;
      states
        ..forget(id)
        ..saveDeleted(states.loadDeleted()..remove(id));
    }
    for (final MapEntry(key: id, value: time)
        in states.loadRestored().entries) {
      if (!await attempt(id, () => engine.markRestored(id))) continue;
      if (states.loadRestored()[id] != time) continue;
      states.saveRestored(states.loadRestored()..remove(id));
    }
  }

  /// What was written in a note just before it was deleted.
  Future<bool> _sendLast(NoteSync engine, DeletedNote note) async {
    final file = note.file;
    if (file == null) return false;
    final Map<String, dynamic> doc;
    try {
      (doc, _) = await _openAt(file);
    } catch (error) {
      log.warning('A deleted note cannot be read: $error');
      return false;
    }
    if (_needsConversion(doc)) return false;
    return engine.sendLast(
      doc,
      FileNoteAssets.at(file),
      title: p.basename(note.path),
      folder: p.dirname(note.path),
    );
  }

  /// The notes that can come back, whichever device deleted them, the last
  /// first. Without the server, only those of this device: then [isWhole] is
  /// false.
  Future<({List<DeletedNote> notes, bool isWhole})> deletedNotes() async {
    final here = await NoteBin.instance.read();
    final transport = _transport();
    if (transport == null) return (notes: here, isWhole: true);
    final Map<String, Map<String, MetaField>> remote;
    try {
      remote = await transport.listNotes();
    } on SyncException catch (error) {
      log.info('Only the deleted notes of this device: $error');
      return (notes: here, isWhole: false);
    }
    bool isAlive(String? id) => switch (remote[id]) {
      null => false,
      final meta => meta['deleted']?.value != true,
    };
    final states = await _states();
    final deleted = states.loadDeleted(), restored = states.loadRestored();
    final known = {for (final note in here) ?note.noteId, ...restored.keys};
    final since = clock().subtract(NoteBin.keeps).millisecondsSinceEpoch;
    return (
      notes: [
        for (final note in here)
          // brought back on another device
          if (!note.isSent ||
              deleted.containsKey(note.noteId) ||
              !isAlive(note.noteId))
            note,
        for (final MapEntry(key: id, value: meta) in remote.entries)
          if (meta['deleted'] case MetaField(value: true, :final timestamp)
              when timestamp > since &&
                  !known.contains(id) &&
                  // the server marks a note this way while it makes it
                  meta['title']?.value is String)
            DeletedNote(
              path: _path(meta['folder']?.value, meta['title']?.value),
              deletedAt: .fromMillisecondsSinceEpoch(timestamp),
              noteId: id,
              isSent: true,
            ),
      ]..sort((a, b) => b.deletedAt.compareTo(a.deletedAt)),
      isWhole: true,
    );
  }

  /// Brings a deleted note back, on every device, and returns where it is.
  /// Throws a [SyncException] when only the server has it and doesn't answer.
  Future<String> restore(DeletedNote note) async {
    final states = await _states();
    final id = note.noteId;
    if (note.files != null) {
      final isAlive = id != null && await pathOf(id) != null;
      if (id != null && !isAlive) {
        // First: a note the server says is deleted goes away as soon as it's
        // seen here.
        states
          ..saveDeleted(states.loadDeleted()..remove(id))
          ..saveRestored(
            states.loadRestored()..[id] = DateTime.now().millisecondsSinceEpoch,
          );
        if (note.sync case final sync?) states.save(id, .fromJson(sync));
      }
      final path = await NoteBin.instance.bringBack(note, asNew: isAlive);
      if (isLoggedIn) unawaited(syncAll());
      return path;
    }

    final transport = _transport();
    if (transport == null) throw const SyncException('Serveur inconnu');
    final done = Completer<String>();
    unawaited(
      _enqueue(() async {
        try {
          await (await _engine(transport)).markRestored(id!);
          final page = await transport.pull(id, since: 0, limit: 1);
          done.complete(
            await pathOf(id) ??
                await _createFromServer(transport, id, page.meta),
          );
        } catch (error, stackTrace) {
          done.completeError(error, stackTrace);
        }
      }),
    );
    return done.future;
  }

  Future<void> _syncNote(SyncTransport transport, String path) async {
    if (_isOpen(path)) return;
    final file = path + Editor.extension;
    final id = await _idOf(path);
    if (id == null || await _isInStep(transport, path, id)) return;
    final note = await _readNote(path);
    if (note == null) return;
    final _Note(:doc, :tail, :version) = note;

    final outcome = NoteSyncOutcome();
    final engine = await _engine(transport);
    final state = engine.states.load(id);
    // what is in the file, whatever comes next
    final saved = (doc['j'] as List?)?.length ?? 0;
    final changed = await engine.sync(
      doc,
      FileNoteAssets(path),
      title: p.basename(path),
      folder: p.dirname(path),
      outcome: outcome,
    );
    // The note may have been opened, and even closed, while we were talking to
    // the server: what is on the device wins, and the exchange starts over.
    if (_isOpen(path) || FileManager.versionOf(file) != version) {
      return _startOver(engine, path, id, state);
    }
    if (outcome.hasConflict) await _keepCopy(path);
    if (outcome.isDeleted) {
      await FileManager.deleteFile(
        file,
        alsoUpload: false,
        onlyIf: () =>
            !_isOpen(path) &&
            FileManager.versionOf(file) == version &&
            !engine.states.loadRestored().containsKey(id),
      );
      // written in at the last moment, or just brought back: it lives
      if (FileManager.doesFileExist(file)) _startOver(engine, path, id, state);
      return;
    }
    if (changed && !await _writeNote(path, note, tail == null ? null : saved)) {
      return _startOver(engine, path, id, state);
    }
    if (await _moveTo(path, outcome) == path) {
      engine.states.save(id, engine.states.load(id)..file = _stampOf(path));
    }
  }

  /// What was received is not in the note: it has to come again.
  void _startOver(NoteSync engine, String path, String id, SyncState state) {
    engine.states.save(id, state);
    if (!_isOpen(path)) scheduleSync(path);
  }

  /// Whether neither this device nor the server changed the note since they
  /// last agreed. This is known without opening it.
  Future<bool> _isInStep(
    SyncTransport transport,
    String path,
    String id,
  ) async {
    final state = (await _states()).load(id);
    if (state.file == null || state.file != _stampOf(path)) return false;
    final page = await transport.pull(id, since: state.cursor, limit: 1);
    return page.ops.isEmpty && NoteSync.seenIn(page.meta) == state.seen;
  }

  /// Changes whenever the note is written, renamed or moved.
  static String _stampOf(String path) {
    final file = FileManager.getFile(path + Editor.extension).statSync();
    return '$path|${file.size}|${file.modified.microsecondsSinceEpoch}';
  }

  /// The id of each note, as long as its file is the same.
  final _ids = <String, ({String stamp, String id})>{};

  /// The id of a note, without reading its strokes if it can be.
  Future<String?> _idOf(String path) async {
    final file = FileManager.getFile(path + Editor.extension);
    if (!file.existsSync()) return null;
    if (_ids[path] case (:final stamp, :final id)
        when stamp == _stampOf(path)) {
      return id;
    }
    Object? id;
    try {
      if (NoteFile.headIn(file) case final head?) {
        id = NoteFile.read(head)['nid'];
      }
    } catch (error) {
      log.info('$path has to be read whole: $error');
    }
    id ??= (await _readNote(path))?.doc['nid'];
    if (id is! String) {
      log.warning('No note id in $path, skipped');
      return null;
    }
    _ids[path] = (stamp: _stampOf(path), id: id);
    return id;
  }

  /// Where the note with this [id] is on this device, or null if it isn't.
  Future<String?> pathOf(String id) async {
    for (final MapEntry(key: path, value: known) in _ids.entries) {
      if (known.id == id && known.stamp == _stampOf(path)) return path;
    }
    for (final path in await _allNotePaths()) {
      if (await _idOf(path) == id) return path;
    }
    return null;
  }

  /// Another device renamed or moved the note.
  Future<String> _moveTo(String path, NoteSyncOutcome outcome) async {
    final to = _path(
      outcome.folder ?? p.dirname(path),
      outcome.title ?? p.basename(path),
    );
    if (to == path) return path;
    final moved = await FileManager.moveFile(
      path + Editor.extension,
      to + Editor.extension,
    );
    // its tab follows
    OpenNotes.renamed(path, p.withoutExtension(moved));
    return moved;
  }

  static String _pathIn(Map<String, MetaField> meta) =>
      _path(meta['folder']?.value, meta['title']?.value);

  /// A path that stays among the notes, whatever the server says.
  static String _path(Object? folder, Object? title) {
    String safe(String name) =>
        name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '-').trim();
    bool isUsable(String name) => name.replaceAll('.', '').isNotEmpty;
    final name = title is String ? safe(title) : '';
    return [
      '',
      if (folder is String)
        for (final part in folder.split('/').map(safe))
          if (isUsable(part)) part,
      if (isUsable(name)) name else 'Note',
    ].join('/');
  }

  /// Both versions of the note are kept: the one that won, and beside it a new
  /// note with the one that was here. Nothing is ever lost in silence.
  Future<void> _keepCopy(String path) async {
    final note = await FileManager.readFile(path + Editor.extension);
    if (note == null) return;
    final now = DateTime.now();
    String two(int number) => '$number'.padLeft(2, '0');
    final copy = await FileManager.suffixFilePathToMakeItUnique(
      '$path (autre version du ${two(now.day)}-${two(now.month)} à '
      '${two(now.hour)}h${two(now.minute)})',
    );
    final assets = FileNoteAssets(path), copies = FileNoteAssets(copy);
    for (var index = 0; ; index++) {
      final bytes = await assets.read(index);
      if (bytes == null) break;
      await copies.add(bytes);
    }
    final doc = NoteFile.read(note);
    renewIdentity(doc);
    await _writeWhole(copy + Editor.extension, doc);
  }

  /// Returns where the note is now.
  Future<String> _createFromServer(
    SyncTransport transport,
    String noteId,
    Map<String, MetaField> meta,
  ) async {
    final path = await FileManager.suffixFilePathToMakeItUnique(_pathIn(meta));
    final doc = NoteSync.newDocument(noteId);
    final engine = await _engine(transport);
    // The file is not here: whatever this device once knew of the note is stale.
    engine.states.forget(noteId);
    await engine.sync(
      doc,
      FileNoteAssets(path),
      title: p.basename(path),
      folder: p.dirname(path),
    );
    await _writeWhole(path + Editor.extension, doc);
    await NoteBin.instance.forgetSent(noteId);
    return path;
  }

  // --- the files of the notes ----------------------------------------------

  Future<List<String>> _allNotePaths([String directory = '/']) async {
    // the names come back relative to [directory]
    final children = await FileManager.getChildrenOfDirectory(
      directory,
      includeCovers: true,
    );
    if (children == null) return [];
    final prefix = directory.endsWith('/') ? directory : '$directory/';
    return [
      for (final file in children.files) '$prefix$file',
      for (final sub in children.directories)
        ...await _allNotePaths('$prefix$sub'),
    ];
  }

  /// The note as stored, with the Atlas format; `null` if it cannot be read.
  /// An older note is converted first, which is how it gets its identifiers.
  Future<_Note?> _readNote(String path) async {
    final file = path + Editor.extension;
    if (!FileManager.doesFileExist(file)) return null;
    try {
      final version = FileManager.versionOf(file);
      final (doc, tail) = await _openAt(FileManager.getFile(file));
      if (!_needsConversion(doc)) return _Note(doc, tail, version);
      if (_isOpen(path)) return null;
      final core = await EditorCoreInfo.loadFromFilePath(path);
      final (converted, _) = core.saveToBinary(currentPageIndex: null);
      core.dispose();
      final (bytes, newTail) = NoteFile.write(NoteFile.read(converted));
      if (!await FileManager.replaceFile(
        file,
        bytes,
        onlyIf: () => !_isOpen(path) && FileManager.versionOf(file) == version,
      )) {
        return null;
      }
      return _Note(NoteFile.read(bytes), newTail, version + 1);
    } catch (error) {
      log.warning('Cannot read $path for synchronisation: $error');
      return null;
    }
  }

  /// A long note is read on another processor: this one draws the screen.
  static Future<(Map<String, dynamic>, NoteTail?)> _openAt(File file) async {
    if (file.lengthSync() < 1 << 20) {
      return NoteFile.open(await file.readAsBytes());
    }
    final path = file.path;
    return Isolate.run(() => NoteFile.open(File(path).readAsBytesSync()));
  }

  /// A note from Saber, or from an Atlas that did not give notes an id yet.
  static bool _needsConversion(Map<String, dynamic> doc) =>
      ((doc['v'] as num?) ?? 0) < EditorCoreInfo.sbnVersion ||
      doc['nid'] == null;

  /// Writes a [note] that was exchanged, unless its file changed meanwhile:
  /// returns whether it did. Of the journal, the file has the first [saved]
  /// operations, and only the rest is added; without that everything is written.
  Future<bool> _writeNote(String path, _Note note, int? saved) async {
    final file = path + Editor.extension;
    bool isSame() =>
        !_isOpen(path) && FileManager.versionOf(file) == note.version;
    if (!isSame()) return false;
    final _Note(:doc, :tail) = note;
    if (saved == null ||
        tail == null ||
        FileManager.getFile(file).lengthSync() != tail.length) {
      return FileManager.replaceFile(
        file,
        NoteFile.write(doc).$1,
        onlyIf: isSame,
      );
    }
    final ops = [
      for (final op in (doc['j'] as List? ?? const []).skip(saved))
        op as Map<String, dynamic>,
    ];
    final added = {
      for (final op in ops)
        if (op['o'] == JournalOpKind.add.name) op['s'],
    };
    final bytes = NoteFile.writeNext(
      tail,
      head: doc,
      strokes: added.isEmpty
          ? const []
          : [
              for (final strokes in [
                for (final page in doc['z'] as List? ?? const [])
                  (page as Map)['s'],
                doc['e'],
              ])
                for (final stroke in strokes as List? ?? const [])
                  if (added.contains((stroke as Map)['id']))
                    stroke as Map<String, dynamic>,
            ],
      ops: ops,
    );
    return FileManager.appendToNote(
      file,
      bytes,
      onlyIf: isSame,
      alsoUpload: false,
    );
  }

  static Future<void> _writeWhole(String file, Map<String, dynamic> doc) =>
      FileManager.writeFile(
        file,
        NoteFile.write(doc).$1,
        awaitWrite: true,
        alsoUpload: false,
      );
}

/// A note as it is in its file: what it holds, where its file ends if it can be
/// added to, and which version of the file it is.
class const _Note(
  final Map<String, dynamic> doc,
  final NoteTail? tail,
  final int version,
);

/// The files of a note on disk: `/Maths.sbn2.0`, `/Maths.sbn2.1`…
class FileNoteAssets implements NoteAssets {
  new(String notePath)
    : this.at(FileManager.getFile(notePath + Editor.extension));

  /// Those of the note in this [file], wherever it is.
  new at(File file) : _note = file.path;

  final String _note;

  File _file(int index) => File('$_note.$index');

  @override
  Future<Uint8List?> read(int index) async {
    final file = _file(index);
    return file.existsSync() ? file.readAsBytes() : null;
  }

  @override
  Future<int?> indexOfSha(String sha256Hex) async {
    for (var index = 0; _file(index).existsSync(); index++) {
      final bytes = await _file(index).readAsBytes();
      if (sha256.convert(bytes).toString() == sha256Hex) return index;
    }
    return null;
  }

  @override
  Future<int> add(Uint8List bytes) async {
    var index = 0;
    while (_file(index).existsSync()) {
      index++;
    }
    final file = _file(index);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    return index;
  }
}
