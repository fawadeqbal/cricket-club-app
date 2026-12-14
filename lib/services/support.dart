import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/env.dart';
import '../data/api/api_client.dart';
import '../data/app_state.dart';
import '../data/backend.dart' show Auth;

/// The kinds of question a ticket can be about, in the order the form shows
/// them (support_open's p_category).
const supportCategories = ['general', 'account', 'billing', 'scoring', 'live', 'bug', 'other'];

/// A ticket's life: open → in_progress → waiting_on_user → resolved → closed.
/// The person's reply moves waiting_on_user or resolved back to open.
const supportStatuses = ['open', 'in_progress', 'waiting_on_user', 'resolved', 'closed'];

/// Files support takes: what the bucket allows, by extension.
const supportFileTypes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'gif': 'image/gif',
  'pdf': 'application/pdf',
  'txt': 'text/plain',
  'mp4': 'video/mp4',
};

/// At most this many files in one message, each at most [supportMaxBytes].
const supportMaxFiles = 5;
const supportMaxBytes = 10 * 1024 * 1024;

DateTime _time(Object? v, [DateTime? or]) =>
    (v == null ? null : DateTime.tryParse('$v')?.toLocal()) ?? or ?? DateTime.now();

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

/// One row of "my tickets" (support_my_tickets).
class SupportTicket {
  final String id;
  final int number;
  final String subject;
  final String category;
  final String status;
  final DateTime lastMessageAt;

  /// Who wrote last: 'user' or 'admin'.
  final String lastFrom;

  /// Support's replies not read yet.
  final int unread;
  final DateTime createdAt;
  final String preview;

  const SupportTicket({
    required this.id,
    required this.number,
    required this.subject,
    this.category = 'general',
    this.status = 'open',
    required this.lastMessageAt,
    this.lastFrom = 'user',
    this.unread = 0,
    required this.createdAt,
    this.preview = '',
  });

  bool get closed => status == 'closed';

  factory SupportTicket.fromJson(Map<String, dynamic> j) {
    final last = _time(j['lastMessageAt']);
    return SupportTicket(
      id: '${j['id']}',
      number: _int(j['number']),
      subject: '${j['subject'] ?? ''}',
      category: '${j['category'] ?? 'general'}',
      status: '${j['status'] ?? 'open'}',
      lastMessageAt: last,
      lastFrom: '${j['lastFrom'] ?? 'user'}',
      unread: _int(j['unread']),
      createdAt: _time(j['createdAt'], last),
      preview: '${j['preview'] ?? ''}',
    );
  }

  SupportTicket copyWith({String? status, int? unread}) => SupportTicket(
        id: id,
        number: number,
        subject: subject,
        category: category,
        status: status ?? this.status,
        lastMessageAt: lastMessageAt,
        lastFrom: lastFrom,
        unread: unread ?? this.unread,
        createdAt: createdAt,
        preview: preview,
      );
}

/// A file on a message: in the private support-files bucket.
class SupportFile {
  final String path;
  final String name;
  final int size;
  final String type;
  const SupportFile({required this.path, required this.name, this.size = 0, this.type = ''});

  bool get isImage {
    if (type.startsWith('image/')) return true;
    if (type.isNotEmpty) return false;
    final dot = name.lastIndexOf('.');
    return const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic'}
        .contains(dot < 0 ? '' : name.substring(dot + 1).toLowerCase());
  }

  factory SupportFile.fromJson(Object? v) {
    if (v is String) return SupportFile(path: v, name: v.split('/').last);
    final j = Map<String, dynamic>.from(v as Map);
    final path = '${j['path'] ?? ''}';
    return SupportFile(
      path: path,
      name: '${j['name'] ?? path.split('/').last}',
      size: _int(j['size']),
      type: '${j['type'] ?? ''}',
    );
  }
}

/// One line of a conversation: words and files, or a change of state
/// ([isEvent]; [body] is then the new status).
class SupportMessage {
  final String id;
  final bool fromAdmin;
  final String kind;
  final String body;
  final List<SupportFile> files;
  final DateTime at;
  final String author;

  const SupportMessage({
    required this.id,
    this.fromAdmin = false,
    this.kind = 'message',
    this.body = '',
    this.files = const [],
    required this.at,
    this.author = '',
  });

  bool get isEvent => kind == 'event';

  factory SupportMessage.fromJson(Map<String, dynamic> j) => SupportMessage(
        id: '${j['id']}',
        fromAdmin: j['fromAdmin'] == true,
        kind: '${j['kind'] ?? 'message'}',
        body: '${j['body'] ?? ''}',
        files: [for (final f in (j['files'] as List? ?? const [])) SupportFile.fromJson(f)],
        at: _time(j['at']),
        author: '${j['author'] ?? ''}',
      );
}

/// A whole ticket with its messages (support_ticket and friends).
class SupportThread {
  final String id;
  final int number;
  final String subject;
  final String category;
  final String status;
  final String priority;
  final String source;
  final String name, email, phone;
  final String? clubId, clubName;
  final String fileKey;
  final DateTime createdAt, updatedAt, lastMessageAt;
  final DateTime? resolvedAt, closedAt;
  final List<SupportMessage> messages;

  const SupportThread({
    required this.id,
    required this.number,
    required this.subject,
    this.category = 'general',
    this.status = 'open',
    this.priority = 'normal',
    this.source = 'app',
    this.name = '',
    this.email = '',
    this.phone = '',
    this.clubId,
    this.clubName,
    this.fileKey = '',
    required this.createdAt,
    required this.updatedAt,
    required this.lastMessageAt,
    this.resolvedAt,
    this.closedAt,
    this.messages = const [],
  });

  bool get closed => status == 'closed';

  /// When a resolved ticket closes by itself.
  DateTime? get autoClosesAt => status == 'resolved' ? resolvedAt?.add(const Duration(days: 7)) : null;

  factory SupportThread.fromJson(Map<String, dynamic> j) {
    final created = _time(j['createdAt']);
    return SupportThread(
      id: '${j['id']}',
      number: _int(j['number']),
      subject: '${j['subject'] ?? ''}',
      category: '${j['category'] ?? 'general'}',
      status: '${j['status'] ?? 'open'}',
      priority: '${j['priority'] ?? 'normal'}',
      source: '${j['source'] ?? 'app'}',
      name: '${j['name'] ?? ''}',
      email: '${j['email'] ?? ''}',
      phone: '${j['phone'] ?? ''}',
      clubId: j['clubId'] as String?,
      clubName: j['clubName'] as String?,
      fileKey: '${j['fileKey'] ?? ''}',
      createdAt: created,
      updatedAt: _time(j['updatedAt'], created),
      lastMessageAt: _time(j['lastMessageAt'], created),
      resolvedAt: j['resolvedAt'] == null ? null : _time(j['resolvedAt']),
      closedAt: j['closedAt'] == null ? null : _time(j['closedAt']),
      messages: [
        for (final m in (j['messages'] as List? ?? const [])) SupportMessage.fromJson(Map<String, dynamic>.from(m as Map))
      ],
    );
  }

  SupportThread copyWith({String? status, List<SupportMessage>? messages, DateTime? resolvedAt, DateTime? closedAt}) =>
      SupportThread(
        id: id,
        number: number,
        subject: subject,
        category: category,
        status: status ?? this.status,
        priority: priority,
        source: source,
        name: name,
        email: email,
        phone: phone,
        clubId: clubId,
        clubName: clubName,
        fileKey: fileKey,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
        lastMessageAt: messages != null ? DateTime.now() : lastMessageAt,
        resolvedAt: resolvedAt ?? this.resolvedAt,
        closedAt: closedAt ?? this.closedAt,
        messages: messages ?? this.messages,
      );

  /// This thread as a row of the list.
  SupportTicket get row {
    final words = messages.where((m) => !m.isEvent).toList();
    final last = words.isEmpty ? null : words.last;
    return SupportTicket(
      id: id,
      number: number,
      subject: subject,
      category: category,
      status: status,
      lastMessageAt: last?.at ?? lastMessageAt,
      lastFrom: last?.fromAdmin == true ? 'admin' : 'user',
      createdAt: createdAt,
      preview: last == null ? '' : (last.body.length > 140 ? last.body.substring(0, 140) : last.body),
    );
  }
}

/// A file picked on the phone, not sent yet.
class SupportUpload {
  final String name;
  final Uint8List bytes;
  final String type;
  const SupportUpload({required this.name, required this.bytes, required this.type});

  bool get isImage => type.startsWith('image/');

  /// The content type for [name], or null when support doesn't take it.
  static String? typeOf(String name) {
    final dot = name.lastIndexOf('.');
    return supportFileTypes[dot < 0 ? '' : name.substring(dot + 1).toLowerCase()];
  }
}

/// Why a step failed, as a key of the strings table.
class SupportError implements Exception {
  final String key;
  const SupportError(this.key);
  @override
  String toString() => 'SupportError($key)';

  /// Reads the server's refusal (support_* raise these codes).
  static SupportError from(Object e) {
    if (e is SupportError) return e;
    if (e is PostgrestException) {
      final m = e.message.toLowerCase();
      if (e.code == '54000') return const SupportError('hs_err_busy');
      if (m.contains('closed')) return const SupportError('hs_err_closed');
      if (e.code == 'P0002') return const SupportError('hs_err_missing');
      if (e.code == '42501') return const SupportError('hs_err_signin');
      if (m.contains('5 files')) return const SupportError('hs_err_too_many');
      if (e.code == '22023') return const SupportError('hs_err_check');
    }
    if (e is ApiException) {
      final m = e.message.toLowerCase();
      if (e.status == 429) return const SupportError('hs_err_busy');
      if (m.contains('closed')) return const SupportError('hs_err_closed');
      if (e.status == 404) return const SupportError('hs_err_missing');
      if (e.status == 401 || e.status == 403) return const SupportError('hs_err_signin');
      if (m.contains('5 files')) return const SupportError('hs_err_too_many');
      if (e.status == 400 || e.status == 422) return const SupportError('hs_err_check');
      if (e.status == 413) return const SupportError('hs_err_too_big');
    }
    if (e is StorageException) return const SupportError('hs_err_upload');
    if (e is TimeoutException) return const SupportError('hs_err_net');
    final t = '$e'.toLowerCase();
    if (t.contains('socket') || t.contains('host lookup') || t.contains('clientexception')) {
      return const SupportError('hs_err_net');
    }
    return const SupportError('hs_err');
  }
}

/// Help and support: this person's tickets with Club Manager support.
/// Talks to the support_* functions; without a server (the demo, or not
/// signed in) it keeps sample tickets in memory, so every screen still works.
class SupportCenter extends ChangeNotifier {
  SupportCenter._();
  static final instance = SupportCenter._();

  static const bucket = 'support-files';

  List<SupportTicket> tickets = const [];
  bool loading = false;
  bool loaded = false;

  /// The list couldn't be fetched; what shows is the last copy.
  bool stale = false;

  /// No server: tickets live on this phone only.
  bool demo = false;

  String? _user;
  String? _clubId;
  final _threads = <String, SupportThread>{}; // demo, and the last copy read
  final _local = <String, Uint8List>{}; // files picked on this phone, by path
  final _signed = <String, (String, DateTime)>{};

  /// Support replies not read yet, over all tickets.
  int get unread => tickets.fold(0, (a, t) => a + t.unread);

  /// The new API is in use (and this isn't the demo).
  bool get _api => !demo && Env.useApi && _user != null;
  ApiClient get _http => ApiClient.instance;

  SupabaseClient? get _db {
    if (demo || Env.useApi) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// The last copy of a ticket read, if any (shows at once while the
  /// fresh one loads).
  SupportThread? cached(String id) => _threads[id];

  /// The bytes of a file picked on this phone, so it shows without a fetch.
  Uint8List? localBytes(String path) => _local[path];

  /// Called when a club opens. Picks the server or the demo.
  Future<void> attach(AppState s) async {
    _clubId = s.connected ? s.club.id : null;
    final user = s.connected ? Auth.userId : null;
    if (user == null) {
      if (!demo || !loaded) _loadDemo(s.lang);
      return;
    }
    if (_user != user) {
      _user = user;
      demo = false;
      tickets = const [];
      _threads.clear();
      loaded = false;
      notifyListeners();
    }
    await refresh();
  }

  /// Forget everything (sign out).
  void detach() {
    _user = null;
    tickets = const [];
    _threads.clear();
    _local.clear();
    _signed.clear();
    loaded = false;
    demo = false;
    notifyListeners();
  }

  void _loadDemo(String lang) {
    _user = null;
    demo = true;
    stale = false;
    _threads
      ..clear()
      ..addEntries([for (final t in demoSupport(lang: lang)) MapEntry(t.id, t)]);
    _rows(unread: {'demo-1042': 1});
    loaded = true;
    notifyListeners();
  }

  /// Rebuilds the list from the demo threads, newest first.
  void _rows({Map<String, int> unread = const {}}) {
    final old = {for (final t in tickets) t.id: t.unread};
    final rows = [
      for (final t in _threads.values) t.row.copyWith(unread: unread[t.id] ?? old[t.id] ?? 0),
    ]..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
    tickets = rows;
  }

  /// A push about a ticket arrived, or the person pulled to refresh.
  void pushed() => unawaited(refresh());

  Future<void> refresh() async {
    final db = _db;
    if (demo || (db == null && !_api) || _user == null || loading) return;
    loading = true;
    notifyListeners();
    try {
      final rows = _api
          ? await _http.get('/support/tickets').timeout(const Duration(seconds: 12))
          : await db!.rpc('support_my_tickets').timeout(const Duration(seconds: 12));
      tickets = parseTickets(rows);
      stale = false;
    } catch (e) {
      debugPrint('support tickets: $e');
      stale = true;
    } finally {
      loaded = true;
      loading = false;
      notifyListeners();
    }
  }

  /// One ticket with its messages. Reading it clears its unread count.
  Future<SupportThread> ticket(String id) async {
    final db = _db;
    if (demo || (db == null && !_api)) {
      // Not inside the build that asked (the unread count changes).
      await Future<void>.value();
      final t = _threads[id];
      if (t == null) throw const SupportError('hs_err_missing');
      _seen(id);
      return t;
    }
    try {
      final r = _api
          ? await _http.get('/support/tickets/$id').timeout(const Duration(seconds: 12))
          : await db!.rpc('support_ticket', params: {'p_id': id}).timeout(const Duration(seconds: 12));
      final t = _keep(r);
      _seen(id);
      return t;
    } catch (e) {
      throw SupportError.from(e);
    }
  }

  void _seen(String id) {
    if (!tickets.any((t) => t.id == id && t.unread > 0)) return;
    tickets = [for (final t in tickets) t.id == id ? t.copyWith(unread: 0) : t];
    notifyListeners();
  }

  /// Keeps a thread the server sent back, and its row in the list.
  SupportThread _keep(Object? json) {
    final t = SupportThread.fromJson(Map<String, dynamic>.from(json as Map));
    _threads[t.id] = t;
    final row = t.row;
    final old = tickets.where((x) => x.id == t.id).firstOrNull;
    tickets = [
      if (old == null) row,
      for (final x in tickets) x.id == t.id ? row.copyWith(unread: 0) : x,
    ]..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
    notifyListeners();
    return t;
  }

  /// Checks files before anything is sent.
  static void check(List<SupportUpload> files) {
    if (files.length > supportMaxFiles) throw const SupportError('hs_err_too_many');
    for (final f in files) {
      if (f.bytes.length > supportMaxBytes) throw const SupportError('hs_err_too_big');
      if (!supportFileTypes.values.contains(f.type)) throw const SupportError('hs_err_type');
    }
  }

  /// A new ticket. Its files go up once the ticket exists (they need its
  /// folder) and are then added to the first message. [filesFailed] is true
  /// when the ticket was opened but its files didn't make it.
  Future<({SupportThread thread, bool filesFailed})> open({
    required String subject,
    required String body,
    String category = 'general',
    List<SupportUpload> files = const [],
  }) async {
    final subj = subject.trim(), text = body.trim();
    if (subj.isEmpty || text.isEmpty) throw const SupportError('hs_err_check');
    check(files);
    final db = _db;
    if (demo || (db == null && !_api)) {
      if (!demo) throw const SupportError('hs_err_signin');
      final now = DateTime.now();
      final n = _threads.values.fold(1000, (a, t) => max(a, t.number)) + 1;
      final id = 'demo-$n';
      final t = SupportThread(
        id: id,
        number: n,
        subject: subj,
        category: supportCategories.contains(category) ? category : 'general',
        fileKey: 'demo-$n',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
        messages: [
          SupportMessage(id: '$id-1', body: text, at: now, author: 'You', files: _demoFiles(id, files)),
        ],
      );
      _threads[id] = t;
      _rows();
      notifyListeners();
      return (thread: t, filesFailed: false);
    }
    final Map<String, dynamic> made;
    try {
      final cat = supportCategories.contains(category) ? category : 'general';
      final r = _api
          ? await _http.post('/support/tickets', {
              'subject': subj,
              'body': text,
              'category': cat,
              'clubId': ?_clubId,
            }).timeout(const Duration(seconds: 15))
          : await db!.rpc('support_open', params: {
              'p_subject': subj,
              'p_body': text,
              'p_category': cat,
              'p_club': _clubId,
            }).timeout(const Duration(seconds: 15));
      made = Map<String, dynamic>.from(r as Map);
    } catch (e) {
      throw SupportError.from(e);
    }
    final id = '${made['id']}';
    var failed = false;
    if (files.isNotEmpty) {
      try {
        final up = await _upload(db, '${made['fileKey']}', files, ticketId: id);
        final r = _api
            ? await _http.post('/support/tickets/$id/messages/${made['messageId']}/files', {'files': up})
            : await db!.rpc('support_attach', params: {'p_id': id, 'p_message': '${made['messageId']}', 'p_files': up});
        return (thread: _keep(r), filesFailed: false);
      } catch (e) {
        debugPrint('support files: $e');
        failed = true;
      }
    }
    try {
      return (thread: await ticket(id), filesFailed: failed);
    } catch (_) {
      // Opened, but not read back: a thin copy until the next load.
      final now = DateTime.now();
      final t = SupportThread(
        id: id,
        number: _int(made['number']),
        subject: subj,
        category: category,
        fileKey: '${made['fileKey']}',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
        messages: [SupportMessage(id: '${made['messageId']}', body: text, at: now)],
      );
      _threads[id] = t;
      unawaited(refresh());
      return (thread: t, filesFailed: failed);
    }
  }

  /// The person writes again. Reopens a ticket that was waiting on them or
  /// resolved; refused on a closed one.
  Future<SupportThread> reply(SupportThread t, String body, {List<SupportUpload> files = const []}) async {
    final text = body.trim();
    if (text.isEmpty && files.isEmpty) throw const SupportError('hs_err_empty');
    if (t.closed) throw const SupportError('hs_err_closed');
    check(files);
    final db = _db;
    if (demo || (db == null && !_api)) {
      if (!demo) throw const SupportError('hs_err_signin');
      final cur = _threads[t.id] ?? t;
      final now = DateTime.now();
      final k = cur.messages.length;
      final msgs = [
        ...cur.messages,
        SupportMessage(id: '${t.id}-${k + 1}', body: text, at: now, author: 'You', files: _demoFiles(t.id, files)),
        if (cur.status == 'waiting_on_user' || cur.status == 'resolved')
          SupportMessage(id: '${t.id}-${k + 2}', kind: 'event', body: 'open', at: now, author: 'You'),
      ];
      final reopen = cur.status == 'waiting_on_user' || cur.status == 'resolved';
      final next = SupportThread(
        id: cur.id,
        number: cur.number,
        subject: cur.subject,
        category: cur.category,
        status: reopen ? 'open' : cur.status,
        fileKey: cur.fileKey,
        createdAt: cur.createdAt,
        updatedAt: now,
        lastMessageAt: now,
        messages: msgs,
      );
      _threads[t.id] = next;
      _rows();
      notifyListeners();
      return next;
    }
    try {
      final up = files.isEmpty ? const <Map<String, String>>[] : await _upload(db, t.fileKey, files, ticketId: t.id);
      final r = _api
          ? await _http.post('/support/tickets/${t.id}/replies', {'body': text, 'files': up})
              .timeout(const Duration(seconds: 15))
          : await db!
              .rpc('support_reply', params: {'p_id': t.id, 'p_body': text, 'p_files': up})
              .timeout(const Duration(seconds: 15));
      return _keep(r);
    } catch (e) {
      throw SupportError.from(e);
    }
  }

  /// The person closes their own ticket.
  Future<SupportThread> close(SupportThread t) async {
    final db = _db;
    if (demo || (db == null && !_api)) {
      if (!demo) throw const SupportError('hs_err_signin');
      final cur = _threads[t.id] ?? t;
      final now = DateTime.now();
      final next = cur.copyWith(
        status: 'closed',
        closedAt: now,
        messages: [
          ...cur.messages,
          SupportMessage(id: '${t.id}-${cur.messages.length + 1}', kind: 'event', body: 'closed', at: now, author: 'You'),
        ],
      );
      _threads[t.id] = next;
      _rows();
      notifyListeners();
      return next;
    }
    try {
      final r = _api
          ? await _http.post('/support/tickets/${t.id}/close').timeout(const Duration(seconds: 15))
          : await db!.rpc('support_close', params: {'p_id': t.id}).timeout(const Duration(seconds: 15));
      return _keep(r);
    } catch (e) {
      throw SupportError.from(e);
    }
  }

  /// Whether files are read as bytes ([fileBytes]) rather than by a link.
  bool get filesAsBytes => _api;

  /// A file's bytes from the API (kept for the next time).
  Future<Uint8List?> fileBytes(String path) async {
    final hit = _local[path];
    if (hit != null) return hit;
    if (!_api) return null;
    try {
      final b = Uint8List.fromList(await _http.getBytes('/support/files/$path'));
      _local[path] = b;
      return b;
    } catch (e) {
      debugPrint('support file: $e');
      return null;
    }
  }

  /// A short-lived link to a file, for a thumbnail or to open it.
  Future<String?> signedUrl(String path) async {
    final hit = _signed[path];
    if (hit != null && hit.$2.isAfter(DateTime.now())) return hit.$1;
    if (_api) return null; // read with [fileBytes]: the API's files need the sign-in
    final db = _db;
    if (demo || db == null) return null;
    try {
      final url = await db.storage.from(bucket).createSignedUrl(path, 3600);
      _signed[path] = (url, DateTime.now().add(const Duration(minutes: 50)));
      return url;
    } catch (e) {
      debugPrint('support file link: $e');
      return null;
    }
  }

  /// Puts files in the ticket's folder (`t/<fileKey>/...`) and returns them
  /// as a message lists them.
  Future<List<Map<String, String>>> _upload(SupabaseClient? db, String key, List<SupportUpload> files,
      {required String ticketId}) async {
    final out = <Map<String, String>>[];
    if (db == null) {
      // The API names the file and puts it in the ticket's folder.
      for (final f in files) {
        final r = await _http.upload('POST', '/support/tickets/$ticketId/files', f.bytes,
            filename: safeFileName(f.name), contentType: f.type);
        final path = '${(r as Map)['path']}';
        _local[path] = f.bytes;
        out.add({'path': path, 'name': f.name.length > 120 ? f.name.substring(0, 120) : f.name});
      }
      return out;
    }
    for (final f in files) {
      final path = 't/$key/${_random()}-${safeFileName(f.name)}';
      await db.storage.from(bucket).uploadBinary(path, f.bytes, fileOptions: FileOptions(contentType: f.type));
      _local[path] = f.bytes;
      out.add({'path': path, 'name': f.name.length > 120 ? f.name.substring(0, 120) : f.name});
    }
    return out;
  }

  List<SupportFile> _demoFiles(String id, List<SupportUpload> files) => [
        for (final (i, f) in files.indexed) _demoFile(id, i, f),
      ];

  SupportFile _demoFile(String id, int i, SupportUpload f) {
    final path = 't/$id/${_random()}-$i-${safeFileName(f.name)}';
    _local[path] = f.bytes;
    return SupportFile(path: path, name: f.name, size: f.bytes.length, type: f.type);
  }

  static final _rng = Random.secure();
  static String _random() => List.generate(12, (_) => _rng.nextInt(36).toRadixString(36)).join();

  @visibleForTesting
  void debugSet(List<SupportThread> threads,
      {bool isDemo = true, Map<String, int> unread = const {}, Map<String, Uint8List> files = const {}}) {
    demo = isDemo;
    _user = isDemo ? null : 'test';
    _threads
      ..clear()
      ..addEntries([for (final t in threads) MapEntry(t.id, t)]);
    tickets = const [];
    _rows(unread: unread);
    _local
      ..clear()
      ..addAll(files);
    loaded = true;
    loading = false;
    stale = false;
    notifyListeners();
  }
}

/// The rows support_my_tickets returns.
List<SupportTicket> parseTickets(Object? rows) => [
      for (final r in (rows as List? ?? const [])) SupportTicket.fromJson(Map<String, dynamic>.from(r as Map)),
    ];

/// A file name that is safe in a storage path: letters, digits, dot, dash
/// and underscore, at most 80 characters, never empty.
String safeFileName(String name) {
  var s = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_').replaceAll(RegExp(r'_+'), '_');
  s = s.replaceAll(RegExp(r'^[._]+'), '');
  if (s.length > 80) {
    final dot = s.lastIndexOf('.');
    final ext = dot > 0 && s.length - dot <= 6 ? s.substring(dot) : '';
    s = s.substring(0, 80 - ext.length) + ext;
  }
  return s.isEmpty ? 'file' : s;
}

/// Sample tickets for the demo club, one at each interesting stage.
List<SupportThread> demoSupport({String lang = 'en', DateTime? now}) {
  final t = now ?? DateTime.now();
  final ur = lang == 'ur';
  const team = 'Club Manager support';
  DateTime ago(int minutes) => t.subtract(Duration(minutes: minutes));
  SupportMessage m(String id, int at, String body, {bool admin = false, List<SupportFile> files = const []}) =>
      SupportMessage(id: id, fromAdmin: admin, body: body, at: ago(at), author: admin ? team : 'Fawad Iqbal', files: files);
  SupportMessage ev(String id, int at, String status, {bool admin = true}) =>
      SupportMessage(id: id, fromAdmin: admin, kind: 'event', body: status, at: ago(at), author: admin ? team : 'Fawad Iqbal');

  return [
    SupportThread(
      id: 'demo-1042',
      number: 1042,
      subject: ur ? 'لائیو اسٹریم 20 منٹ بعد رک جاتی ہے' : 'Live stream stops after 20 minutes',
      category: 'live',
      status: 'waiting_on_user',
      fileKey: 'demo-1042',
      createdAt: ago(60 * 26),
      updatedAt: ago(35),
      lastMessageAt: ago(35),
      messages: [
        m('a1', 60 * 26,
            ur
                ? 'کل کے میچ میں فیس بک لائیو تقریباً 20 منٹ بعد رک گیا۔ اسکرین شاٹ ساتھ ہے۔'
                : 'During yesterday\'s match the Facebook live stopped after about 20 minutes. Screenshot attached.',
            files: const [SupportFile(path: 't/demo-1042/a-stream.png', name: 'stream.png', size: 182000, type: 'image/png')]),
        ev('a2', 60 * 3, 'in_progress'),
        m('a3', 35,
            ur
                ? 'شکریہ! یہ اکثر فون کی بیٹری سیونگ کی وجہ سے ہوتا ہے۔ کیا آپ اسٹریم کے دوران فون چارج پر رکھتے ہیں؟ یہ گائیڈ بھی دیکھیں۔'
                : 'Thanks! This is usually the phone\'s battery saver. Was the phone on charge while streaming? The guide below shows the setting to change.',
            admin: true,
            files: const [
              SupportFile(path: 't/demo-1042/b-guide.pdf', name: 'Battery-saver-guide.pdf', size: 240000, type: 'application/pdf')
            ]),
        ev('a4', 35, 'waiting_on_user'),
      ],
    ),
    SupportThread(
      id: 'demo-1037',
      number: 1037,
      subject: ur ? 'فیس کی رسید پر غلط مہینہ' : 'Fee receipt shows the wrong month',
      category: 'billing',
      status: 'resolved',
      fileKey: 'demo-1037',
      createdAt: ago(60 * 24 * 3),
      updatedAt: ago(60 * 20),
      lastMessageAt: ago(60 * 20),
      resolvedAt: ago(60 * 20),
      messages: [
        m('b1', 60 * 24 * 3,
            ur ? 'Ali Khan کی رسید پر نومبر کی بجائے اکتوبر لکھا ہے۔' : 'Ali Khan\'s receipt says October instead of November.'),
        ev('b2', 60 * 24 * 2, 'in_progress'),
        m('b3', 60 * 20,
            ur
                ? 'ٹھیک کر دیا ہے۔ ایپ اپڈیٹ کریں اور رسید دوبارہ شیئر کریں۔'
                : 'Fixed in the latest update. Update the app and share the receipt again.',
            admin: true),
        ev('b4', 60 * 20, 'resolved'),
      ],
    ),
    SupportThread(
      id: 'demo-1029',
      number: 1029,
      subject: ur ? 'دوسرا اسکورر کیسے شامل کریں؟' : 'How do I add a second scorer?',
      category: 'scoring',
      status: 'closed',
      fileKey: 'demo-1029',
      createdAt: ago(60 * 24 * 12),
      updatedAt: ago(60 * 24 * 9),
      lastMessageAt: ago(60 * 24 * 10),
      resolvedAt: ago(60 * 24 * 10),
      closedAt: ago(60 * 24 * 9),
      messages: [
        m('c1', 60 * 24 * 12,
            ur ? 'کیا دو لوگ ایک ہی میچ اسکور کر سکتے ہیں؟' : 'Can two people score the same match?'),
        m('c2', 60 * 24 * 10,
            ur
                ? 'جی ہاں۔ Members میں انہیں Scorer بنائیں، پھر وہ میچ کھول کر اسکور کر سکتے ہیں۔'
                : 'Yes. Make them a Scorer in Members, then they can open the match and score.',
            admin: true),
        ev('c3', 60 * 24 * 10, 'resolved'),
        ev('c4', 60 * 24 * 9, 'closed', admin: false),
      ],
    ),
  ];
}
