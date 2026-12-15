import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/features.dart';
import '../../data/app_state.dart';
import '../../data/repository.dart';
import '../../l10n/strings.dart';
import '../../live/club_live.dart';
import '../../live/live_stream.dart';
import '../../public/share_sheet.dart' show QrPainter;
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/swipe_row.dart';
import '../../widgets/pro_gate.dart';
import '../matches/live_destinations.dart'
    show
        FbAccountGroup,
        FbAvatar,
        audienceLabel,
        destinationTitle,
        groupByAccount,
        LoginState,
        loginEnds,
        loginState,
        pickAudience;
import '../matches/live_setup_card.dart' show FbPublicTipSheet;
import '../../widgets/touch.dart' show withTick;

const fbBlue = Color(0xFF1877F2);

/// Opens Facebook Login for [url] in a tab inside the app and returns the
/// address the server sent the tab back to. [fresh] starts without the
/// browser's Facebook sign-in, to log in as someone else. Throws
/// [PlatformException] 'CANCELED' when the tab is closed.
typedef FbLogin = Future<String> Function(String url, {bool fresh});

Future<String> _webLogin(String url, {bool fresh = false}) =>
    FlutterWebAuth2.authenticate(
      url: url,
      callbackUrlScheme: fbReturnScheme,
      options: FlutterWebAuth2Options(preferEphemeral: fresh),
    );

/// More › Facebook live: connect Facebook accounts once, pick their pages
/// and profiles, then change it later.
class FacebookLiveScreen extends StatefulWidget {
  const FacebookLiveScreen({super.key});

  /// Tests swap the browser tab for a canned answer.
  static FbLogin login = _webLogin;

  @override
  State<FacebookLiveScreen> createState() => _FacebookLiveScreenState();
}

class _FacebookLiveScreenState extends State<FacebookLiveScreen> {
  LiveSettings? s;
  ClubLive? cl;
  bool _web =
      true; // the club's relay runs the studio: every live shows on the website
  bool failed = false;
  bool _busy = false; // Facebook Login is open, or the picks are saving
  Timer? _poll;
  Map<String, DateTime> _logins = {}; // when each account's login ends

  Repository? get repo => context.read<AppState>().repo;

  @override
  void initState() {
    super.initState();
    _load();
    // The camera line shows when the filming phone has the link open.
    _poll = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _refreshCamera(),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final r = repo;
    if (r == null || !r.supportsCameraLinks) {
      setState(() => s = LiveSettings());
      return;
    }
    final clubId = context.read<AppState>().club.id;
    try {
      final settings = await LiveSettings.load(repo: r);
      var row = await r.loadClubLive();
      var web = true;
      try {
        web = await r.cameraStudio() && await r.cameraWebsite();
      } catch (_) {}
      // Pages saved before this screen: the first one becomes the default.
      final first = settings.connected
          .where((d) => d.hasDbId && !d.pending)
          .firstOrNull;
      if (row == null && first != null) {
        row = await r.saveClubLive({'destination_id': first.id});
      }
      final logins = <String, DateTime>{};
      try {
        for (final a in await r.liveAccounts(clubId)) {
          final t = DateTime.tryParse('${a['login_ends'] ?? ''}');
          if (t != null) logins['${a['account_id']}'] = t.toLocal();
        }
      } catch (e) {
        debugPrint('live accounts load failed: $e');
      }
      if (!mounted) return;
      setState(() {
        s = settings;
        _web = web;
        _logins = logins;
        // No row yet: the club's defaults, saved on the first change.
        cl = row == null ? ClubLive() : ClubLive.fromRow(row);
        failed = false;
      });
    } catch (e) {
      debugPrint('facebook live load failed: $e');
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _refreshCamera() async {
    final r = repo;
    if (r == null || cl == null) return;
    try {
      final row = await r.loadClubLive();
      if (row != null && mounted) setState(() => cl = ClubLive.fromRow(row));
    } catch (_) {}
  }

  List<LiveDestination> get _pages => s?.connected ?? const [];

  /// The default page: the saved one, else the first.
  LiveDestination? get _default =>
      _pages.where((d) => d.id == cl?.destinationId).firstOrNull ??
      _pages.firstOrNull;

  /// One Facebook Login for the person's profile and every page they manage,
  /// in a tab that closes by itself; then they tick what to use. [fresh] logs
  /// in as someone else (another Facebook account).
  Future<void> _connect({bool fresh = false}) async {
    final r = repo;
    if (r == null || _busy || !await requirePro(context, 'live_stream')) return;
    if (!await _tipFirst()) return;
    setState(() => _busy = true);
    var closed = false;
    try {
      final state = await r.fbConnectStart();
      if (state == null || state.isEmpty) throw StateError('no code');
      String? back;
      try {
        back = await FacebookLiveScreen.login(
          r.fbConnectUrl(state),
          fresh: fresh,
        );
      } on PlatformException catch (e) {
        if (e.code != 'CANCELED') rethrow;
        closed = true; // closed the tab before Facebook was done
      }
      if (back != null) {
        final q = Uri.parse(back).queryParameters;
        final err = q['error'];
        if (err != null) {
          if (err != 'cancelled' && mounted) {
            _say(context.tr('fbl_login_failed', {'reason': err}));
          }
        } else {
          await _pick(q['choice'] ?? '');
        }
      }
    } catch (e) {
      debugPrint('facebook connect failed: $e');
      if (mounted) toast(context, context.tr('fbl_connect_failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (closed && mounted) await _notLoaded(fresh: fresh);
  }

  /// Once on this phone, before Facebook Login: Facebook asks who can see
  /// what this app posts, and only Public keeps the lives public. False
  /// when the sheet was closed without carrying on.
  Future<bool> _tipFirst() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool(FbPublicTipSheet.seenKey) ?? false) return true;
      if (!mounted) return false;
      final go = await showAppSheet<bool>(context, const FbPublicTipSheet());
      if (go != true) return false;
      await p.setBool(FbPublicTipSheet.seenKey, true);
      return true;
    } catch (_) {
      return true;
    }
  }

  /// After a login: the owner ticks what to use from what Facebook offered.
  Future<void> _pick(String choice) async {
    final r = repo!;
    final opts = await r.fbConnectOptions(choice);
    if (!mounted) return;
    if (opts == null || opts['state'] != 'ok') {
      _say(context.tr('fbl_login_expired'));
      return;
    }
    final ids = await showAppSheet<List<String>>(
      context,
      FbChooseSheet(options: opts),
    );
    if (ids == null) return; // closed: nothing changes
    final done = await r.fbConnectChoose(choice, ids);
    if (done?['state'] != 'ok') {
      if (mounted) _say(context.tr('fbl_login_expired'));
      return;
    }
    await _load();
    if (mounted) toast(context, context.tr('fbl_saved_n', {'n': ids.length}));
  }

  /// The tab was closed before Facebook was done. Often its page never
  /// loaded: on mobile data some networks open Facebook in their own "Data
  /// mode" or "Free mode", and the login stays blank. Try again (on Wi-Fi),
  /// or log in on another device.
  Future<void> _notLoaded({bool fresh = false}) async {
    final act = await showAppSheet<String>(context, const FbNotLoadedSheet());
    if (!mounted) return;
    if (act == 'retry') await _connect(fresh: fresh);
    if (act == 'elsewhere') await _connectElsewhere();
  }

  /// The same login on another phone or a computer: a code to scan or a link
  /// to send, while this phone waits for Facebook to be done there.
  Future<void> _connectElsewhere() async {
    final r = repo;
    if (r == null || _busy || !await requirePro(context, 'live_stream')) return;
    if (!await _tipFirst()) return;
    setState(() => _busy = true);
    try {
      final state = await r.fbConnectStart();
      if (state == null || state.isEmpty) throw StateError('no code');
      if (!mounted) return;
      final choice = await showAppSheet<String>(
        context,
        FbElsewhereSheet(
          url: r.fbConnectElsewhereUrl(state),
          result: () => r.fbConnectResult(state),
        ),
      );
      if (!mounted || choice == null) return; // closed: nothing changes
      if (choice.isEmpty) {
        _say(context.tr('fbl_login_expired'));
        return;
      }
      await _pick(choice);
    } catch (e) {
      debugPrint('facebook connect elsewhere failed: $e');
      if (mounted) toast(context, context.tr('fbl_connect_failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String msg) => showAppDialog<void>(
    context,
    icon: Icons.info_outline,
    title: context.tr('fbl_title'),
    body: msg,
    actions: [DialogAction(context.tr('close'), kind: DialogButton.secondary)],
  );

  Future<void> _save(Map<String, dynamic> fields) async {
    try {
      final row = await repo!.saveClubLive(fields);
      if (row != null && mounted) setState(() => cl = ClubLive.fromRow(row));
    } catch (_) {
      if (mounted) toast(context, context.tr('fbl_save_failed'));
    }
  }

  /// After removing the default, the first one left takes over.
  Future<void> _fixDefault() async {
    if (_pages.any((x) => x.id == cl?.destinationId)) return;
    final next = _pages.where((x) => x.hasDbId).firstOrNull;
    await _save({'destination_id': next?.id});
  }

  Future<void> _page(LiveDestination d) async {
    final isDefault = d.id == _default?.id;
    final act = await showAppSheet<String>(
      context,
      FbPageSheet(dest: d, isDefault: isDefault),
    );
    if (!mounted || act == null) return;
    await _pageAct(d, act);
  }

  /// Does one thing from a page's sheet, or from swiping its row.
  Future<void> _pageAct(LiveDestination d, String act) async {
    switch (act) {
      case 'audience':
        if (await pickAudience(context, s!, d) && mounted) setState(() {});
      case 'reconnect':
        await _connect();
      case 'rename':
        final name = await _askName(d);
        if (name == null) return;
        d.name = name;
        await s!.saveDestination(d);
        if (mounted) setState(() {});
      case 'default':
        await _save({'destination_id': d.id});
      case 'remove':
        final yes = await _confirm(
          context.tr('fbl_remove_q'),
          context.tr('fbl_remove_body'),
          context.tr('fbl_remove_short'),
        );
        if (yes != true) return;
        await s!.deleteDestination(d.id);
        await _fixDefault();
        if (mounted) setState(() {});
    }
  }

  /// The menu on an account: log in again to add or drop its pages, or stop
  /// using all of them.
  Future<void> _account(FbAccountGroup g, String act) async {
    switch (act) {
      case 'change':
        await _connect();
      case 'remove':
        final yes = await _confirm(
          context.tr('fbl_remove_account_q', {'name': g.name}),
          context.tr('fbl_remove_account_body'),
          context.tr('fbl_remove_short'),
        );
        if (yes != true) return;
        for (final d in g.items) {
          await s!.deleteDestination(d.id);
        }
        await _fixDefault();
        if (mounted) setState(() {});
    }
  }

  Future<bool?> _confirm(String title, String body, String yes) =>
      confirmDialog(context, title: title, body: body, yes: yes, danger: true);

  Future<String?> _askName(LiveDestination d) {
    final c = TextEditingController(text: d.name);
    return showAppDialog<String>(
      context,
      icon: Icons.edit_outlined,
      title: context.tr('fbl_rename'),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
      ),
      actions: [
        DialogAction(
          context.tr('save'),
          onPressed: () => Navigator.pop(context, c.text.trim()),
        ),
        DialogAction(context.tr('cancel'), kind: DialogButton.secondary),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = repo;
    Widget body;
    if (r == null || !r.supportsCameraLinks) {
      body = EmptyState(
        icon: Icons.cloud_off,
        title: context.tr('fbl_title'),
        subtitle: context.tr('fbl_need_online'),
      );
    } else if (failed) {
      body = EmptyState(
        icon: Icons.cloud_off,
        title: context.tr('fbl_title'),
        subtitle: context.tr('fbl_load_failed'),
        action: OutlinedButton(
          onPressed: _load,
          child: Text(context.tr('retry')),
        ),
      );
    } else if (s == null) {
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Skeleton.card(),
          const SizedBox(height: 12),
          Skeleton.card(),
        ],
      );
    } else {
      body = _settings();
    }
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('fbl_title'))),
      body: body,
    );
  }

  Widget _continueButton() => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: fbBlue,
      minimumSize: const Size.fromHeight(50),
    ),
    onPressed: _busy ? null : () => _connect(),
    icon: const Icon(Icons.facebook, size: 22),
    label: Text(context.tr('fbl_continue')),
  );

  /// One card per Facebook account: the account on top, then its profile
  /// and pages.
  Widget _accountCard(FbAccountGroup g, LiveDestination? def) {
    final known = g.key.isNotEmpty;
    final ends = loginEnds(g, _logins);
    final login = loginState(ends, DateTime.now());
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
            child: Row(
              children: [
                FbAvatar(
                  g.name.isEmpty ? '?' : g.name,
                  profile: true,
                  size: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        g.name.isEmpty
                            ? context.tr('fbl_account_other')
                            : g.name,
                        style: T.inter(15, 700, C.ink),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        context.tr('fbl_account_sub', {'n': g.items.length}),
                        style: T.sub,
                      ),
                      if (ends != null && login == LoginState.ok)
                        Text(
                          context.tr('fbl_login_ends', {'date': DateFormat('d MMM y').format(ends)}),
                          style: T.sub,
                        ),
                    ],
                  ),
                ),
                AppMenuButton<String>(
                  color: C.muted,
                  onSelected: (a) => _account(g, a),
                  items: [
                    AppMenuItem(
                      value: 'change',
                      icon: Icons.checklist,
                      label: context.tr('fbl_change_pages'),
                    ),
                    AppMenuItem(
                      value: 'remove',
                      icon: Icons.delete_outline,
                      label: context.tr(
                        known ? 'fbl_remove_account' : 'fbl_remove_all',
                      ),
                      danger: true,
                      dividerAbove: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (ends != null && login != LoginState.ok)
            Container(
              key: ValueKey('login_${g.key}'),
              color: login == LoginState.over ? C.overBg : C.dueBg,
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              child: Row(children: [
                Icon(Icons.schedule, size: 18, color: login == LoginState.over ? C.overFg : C.dueFg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    login == LoginState.over
                        ? context.tr('fbl_login_over')
                        : context.tr('fbl_login_soon', {'date': DateFormat('d MMM').format(ends)}),
                    style: T.inter(13, 600, login == LoginState.over ? C.overFg : C.dueFg),
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _connect(),
                  child: Text(context.tr('fbl_reconnect')),
                ),
              ]),
            ),
          const Divider(height: 1, color: C.line),
          for (final (i, x) in g.items.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 66, color: C.line),
            SwipeRow(
              title: destinationTitle(context, x),
              leading: FbAvatar(
                destinationTitle(context, x),
                profile: x.kind == 'profile',
                size: 40,
              ),
              quick: [QuickAction.open(context, () => _page(x))],
              start: SwipeAction.edit(
                context,
                () => _pageAct(x, 'rename'),
                label: context.tr('sw_rename'),
              ),
              end: [SwipeAction.delete(context, () => _pageAct(x, 'remove'))],
              child: InkWell(
                onTap: () => _page(x),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Row(
                    children: [
                      FbAvatar(
                        destinationTitle(context, x),
                        profile: x.kind == 'profile',
                        size: 40,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              destinationTitle(context, x),
                              style: T.inter(15, 600, C.ink),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${context.tr(x.kind == 'profile' ? 'fbl_kind_profile' : 'fbl_kind_page')} · ${audienceLabel(context, x)}',
                              style: T.sub,
                            ),
                          ],
                        ),
                      ),
                      if (x.id == def?.id)
                        StatusBadge(context.tr('fbl_default'), BadgeKind.paid),
                      const SizedBox(width: 2),
                      const Icon(Icons.chevron_right, color: C.muted),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Live settings: where matches go live (the club website always, and
  /// any Facebook pages and profiles), and what every match does.
  Widget _settings() {
    final d = _default;
    final c = cl;
    final groups = groupByAccount(_pages);
    final web = _web;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: InfoBanner(
            c?.autoStart == false
                ? context.tr('fbl_ready_off')
                : d == null && !web
                ? context.tr('ls_ready_none')
                : d == null
                ? context.tr('ls_ready_web')
                : context.tr('ls_ready_fb', {
                    'page': destinationTitle(context, d),
                  }),
            kind: d == null && !web ? BannerKind.warn : BannerKind.ok,
          ),
        ),
        const SizedBox(height: 16),
        SectionLabel(context.tr('ls_places')),
        const SizedBox(height: 6),
        if (web)
          AppCard(
            key: const ValueKey('ls_website'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    color: C.g100,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.language, size: 22, color: C.g700),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('gl_website'),
                        style: T.inter(15, 700, C.ink),
                      ),
                      Text(
                        context.tr((cl?.websiteOn ?? true) ? 'gl_website_sub' : 'ls_website_off'),
                        style: T.sub,
                      ),
                    ],
                  ),
                ),
                Switch(
                  key: const ValueKey('ls_website_switch'),
                  value: cl?.websiteOn ?? true,
                  onChanged: withTick((v) => _save({'website_on': v})),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        for (final g in groups) ...[
          _accountCard(g, d),
          const SizedBox(height: 10),
        ],
        if (groups.isEmpty) ...[
          AppCard(
            key: const ValueKey('ls_facebook_connect'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.facebook, size: 40, color: fbBlue),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.tr('gl_facebook'),
                            style: T.inter(15, 700, C.ink),
                          ),
                          Text(context.tr('ls_fb_sub'), style: T.sub),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _continueButton(),
                Center(
                  child: TextButton(
                    onPressed: _busy ? null : _connectElsewhere,
                    child: Text(
                      context.tr('fbl_elsewhere_link'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ] else
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: fbBlue,
              side: const BorderSide(color: Color(0xFFBFD5FB)),
              minimumSize: const Size.fromHeight(46),
            ),
            onPressed: _busy ? null : () => _connect(fresh: true),
            icon: const Icon(Icons.person_add_alt_1_outlined, size: 20),
            label: Text(context.tr('fbl_add_account')),
          ),
        const SizedBox(height: 10),
        if (c != null) ...[
          const SizedBox(height: 6),
          SectionLabel(context.tr('fbl_every_match')),
          const SizedBox(height: 6),
          ListGroup(
            children: [
              _switch(context.tr('fbl_auto'), null, c.autoStart, (v) {
                setState(() => c.autoStart = v);
                _save({'auto_start': v});
              }),
              if (Features.overlaySwitches)
                _switch(context.tr('fbl_strip'), null, c.strip && c.popups, (
                  v,
                ) {
                  setState(() => c.strip = c.popups = v);
                  _save({'show_strip': v, 'show_popups': v});
                }),
              _switch(
                context.tr('fbl_end_after'),
                context.tr('fbl_end_after_sub'),
                c.endAfterResult,
                (v) {
                  setState(() => c.endAfterResult = v);
                  _save({'end_after_result': v});
                },
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        _lockLine(context.tr('fbl_connect_safe')),
      ],
    );
  }

  Widget _switch(
    String title,
    String? sub,
    bool on,
    ValueChanged<bool> onChanged,
  ) => SwitchListTile(
    value: on,
    onChanged: withTick(onChanged),
    title: Text(title, style: T.inter(14, 600, C.ink)),
    subtitle: sub == null ? null : Text(sub, style: T.inter(12, 400, C.muted)),
  );
}

/// "Page · Public" or "Profile · Friends".
String _pageLine(BuildContext context, LiveDestination d) =>
    '${context.tr(d.kind == 'profile' ? 'fbl_kind_profile' : 'fbl_kind_page')} · ${audienceLabel(context, d)}';

Widget _lockLine(String text) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    const Icon(Icons.lock_outline, size: 16, color: C.muted),
    const SizedBox(width: 8),
    Expanded(
      child: Text(
        text,
        style: T.inter(13, 400, C.muted).copyWith(height: 18 / 13),
      ),
    ),
  ],
);

/// After Facebook Login: the account's profile and pages with tick boxes.
/// Pops the ticked ids (an empty list stops using all of them), or null.
/// After the Facebook tab was closed early: why its page may not load, and
/// two ways on. Pops 'retry', 'elsewhere' or nothing.
class FbNotLoadedSheet extends StatelessWidget {
  const FbNotLoadedSheet({super.key});

  Widget _tip(IconData icon, String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: C.g700),
      const SizedBox(width: 10),
      Expanded(
        child: Text(text, style: T.inter(14, 500, C.ink).copyWith(height: 1.4)),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.tr('fbl_stuck_title'), style: T.h2),
          const SizedBox(height: 6),
          Text(context.tr('fbl_stuck_body'), style: T.sub),
          const SizedBox(height: 16),
          _tip(Icons.wifi_rounded, context.tr('fbl_stuck_wifi')),
          const SizedBox(height: 12),
          _tip(Icons.devices_rounded, context.tr('fbl_stuck_other')),
          const SizedBox(height: 20),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: fbBlue,
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () => Navigator.pop(context, 'retry'),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(context.tr('fbl_try_again')),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () => Navigator.pop(context, 'elsewhere'),
            icon: const Icon(Icons.qr_code_2_rounded),
            label: Text(context.tr('fbl_elsewhere')),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('close')),
          ),
        ],
      ),
    ),
  );
}

/// Facebook Login on another device: a code to scan and the link to copy or
/// send, while this phone asks every few seconds whether Facebook is done
/// there. Pops the choice code, or '' when the login expired.
class FbElsewhereSheet extends StatefulWidget {
  final String url;
  final Future<Map<String, dynamic>?> Function() result;
  final Duration every;
  const FbElsewhereSheet({
    super.key,
    required this.url,
    required this.result,
    this.every = const Duration(seconds: 3),
  });

  @override
  State<FbElsewhereSheet> createState() => _FbElsewhereSheetState();
}

class _FbElsewhereSheetState extends State<FbElsewhereSheet> {
  Timer? _timer;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.every, (_) => _ask());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    try {
      final r = await widget.result();
      if (!mounted) return;
      if (r?['state'] == 'ok' && r?['choice'] is String) {
        _timer?.cancel();
        Navigator.pop(context, r!['choice'] as String);
      } else if (r?['state'] == 'expired') {
        _timer?.cancel();
        Navigator.pop(context, '');
      }
    } catch (_) {
      // No signal for a moment: ask again on the next tick.
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.tr('fbl_elsewhere'), style: T.h2),
          const SizedBox(height: 6),
          Text(context.tr('fbl_elsewhere_body'), style: T.sub),
          const SizedBox(height: 16),
          Center(
            child: SizedBox(
              width: 200,
              height: 200,
              child: CustomPaint(painter: QrPainter(widget.url)),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: widget.url));
                    toast(context, context.tr('link_copied'));
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(context.tr('copy')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => ExportService.shareText(widget.url),
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: Text(context.tr('share_link')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(context.tr('fbl_elsewhere_wait'), style: T.sub),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class FbChooseSheet extends StatefulWidget {
  final Map<String, dynamic> options;
  const FbChooseSheet({super.key, required this.options});
  @override
  State<FbChooseSheet> createState() => _FbChooseSheetState();
}

class _FbChooseSheetState extends State<FbChooseSheet> {
  late final List<Map<String, dynamic>> items = [
    for (final i in widget.options['items'] as List? ?? const [])
      Map<String, dynamic>.from(i as Map),
  ];
  late final Set<String> on = () {
    final already = {
      for (final i in items)
        if (i['on'] == true) i['id'] as String,
    };
    // A new account: everything ticked to start with.
    return already.isEmpty
        ? {for (final i in items) i['id'] as String}
        : already;
  }();

  Widget _tick(Map<String, dynamic> i, String sub) {
    final id = i['id'] as String, name = i['name'] as String? ?? '';
    final profile = i['kind'] == 'profile';
    return CheckboxListTile(
      value: on.contains(id),
      onChanged: withTick(
        (v) => setState(() => v == true ? on.add(id) : on.remove(id)),
      ),
      controlAffinity: ListTileControlAffinity.trailing,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      secondary: FbAvatar(name, profile: profile, size: 40),
      title: Text(
        name,
        style: T.inter(15, 600, C.ink),
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(sub, style: T.sub),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = Map<String, dynamic>.from(
      widget.options['account'] as Map? ?? const {},
    );
    final profile = items.where((i) => i['kind'] == 'profile').toList();
    final pages = items.where((i) => i['kind'] != 'profile').toList();
    final n = on.length;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * .85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('fbl_choose_title'), style: T.h2),
                  const SizedBox(height: 4),
                  Text(context.tr('fbl_choose_sub'), style: T.sub),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      FbAvatar(
                        account['name'] as String? ?? '',
                        profile: true,
                        size: 32,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          account['name'] as String? ?? '',
                          style: T.inter(14, 700, C.ink),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        context.tr('fbl_fb_account'),
                        style: T.inter(12, 500, C.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                children: [
                  if (profile.isNotEmpty) ...[
                    SectionLabel(context.tr('fbl_profile_h')),
                    const SizedBox(height: 6),
                    ListGroup(
                      children: [
                        for (final i in profile)
                          _tick(i, context.tr('fbl_profile_rule')),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  SectionLabel(context.tr('fbl_pages_n', {'n': pages.length})),
                  const SizedBox(height: 6),
                  if (pages.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: C.g50,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(context.tr('fbl_no_pages'), style: T.sub),
                    )
                  else
                    ListGroup(
                      children: [
                        for (final i in pages)
                          _tick(
                            i,
                            [
                              context.tr('fbl_kind_page'),
                              if ((i['category'] as String? ?? '').isNotEmpty)
                                i['category'] as String,
                            ].join(' · '),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: fbBlue,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.pop(context, [
                  for (final i in items)
                    if (on.contains(i['id'])) i['id'] as String,
                ]),
                child: Text(
                  n == 0
                      ? context.tr('save')
                      : context.tr('fbl_use_n', {'n': n}),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tap a page or profile: who can watch, log in again, rename, make it the
/// default, stop using it. Pops 'audience', 'reconnect', 'rename', 'default'
/// or 'remove'.
class FbPageSheet extends StatelessWidget {
  final LiveDestination dest;
  final bool isDefault;
  const FbPageSheet({super.key, required this.dest, required this.isDefault});

  @override
  Widget build(BuildContext context) {
    Widget act(
      String id,
      IconData icon,
      String t, {
      String? sub,
      bool danger = false,
      bool enabled = true,
    }) => ListTile(
      enabled: enabled,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: danger ? C.overBg : C.g50,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 20, color: danger ? C.danger : C.g700),
      ),
      title: Text(t, style: T.inter(15, 600, danger ? C.danger : C.ink)),
      subtitle: sub == null
          ? null
          : Text(sub, style: T.inter(12, 400, C.muted)),
      onTap: () => Navigator.pop(context, id),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                FbAvatar(
                  destinationTitle(context, dest),
                  profile: dest.kind == 'profile',
                  size: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(destinationTitle(context, dest), style: T.h2),
                      Text(_pageLine(context, dest), style: T.sub),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            act(
              'audience',
              Icons.visibility_outlined,
              context.tr('fbl_audience'),
              sub: audienceLabel(context, dest),
            ),
            act(
              'reconnect',
              Icons.link,
              context.tr('fbl_reconnect'),
              sub: context.tr(
                dest.kind == 'profile'
                    ? 'fbl_reconnect_profile_sub'
                    : 'fbl_reconnect_sub',
              ),
            ),
            act('rename', Icons.edit_outlined, context.tr('fbl_rename')),
            act(
              'default',
              Icons.star_outline,
              context.tr('fbl_make_default'),
              sub: isDefault ? context.tr('fbl_is_default') : null,
              enabled: !isDefault,
            ),
            act(
              'remove',
              Icons.remove_circle_outline,
              context.tr(
                dest.kind == 'profile' ? 'fbl_remove_profile' : 'fbl_remove',
              ),
              danger: true,
            ),
            const SizedBox(height: 4),
            _lockLine(context.tr('fbl_changes_everywhere')),
          ],
        ),
      ),
    );
  }
}
