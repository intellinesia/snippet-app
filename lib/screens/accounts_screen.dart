import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../api.dart';
import '../desk/desk_button.dart';
import '../desktop_layout.dart';
import '../mobile_kit.dart';
import '../models.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../inline_flow.dart';
import '../settings_form.dart';
import '../settings_guard.dart';
import '../settings_saves.dart';
import '../widgets.dart';
import 'classifier_settings.dart';
import 'shell_nav.dart';

enum _SignIn { deviceCode, pasteToken, linkAndCode }

class _AccountKind {
  const _AccountKind({
    required this.title,
    required this.footer,
    required this.signIn,
    this.mainRemovable = true,
    this.allowPasteFallback = false,
    this.pasteTitle,
    this.pastePromptHint,
    this.pasteFieldHint,
    this.pasteEmptyError,
  });

  final String title;
  final String footer;
  final _SignIn signIn;
  final bool mainRemovable;
  final bool allowPasteFallback;
  final String? pasteTitle;
  final String? pastePromptHint;
  final String? pasteFieldHint;
  final String? pasteEmptyError;
}

const Map<String, _AccountKind> _kinds = {
  'chatgpt': _AccountKind(
    title: 'ChatGPT',
    footer: 'Sign in with another ChatGPT subscription.',
    signIn: _SignIn.deviceCode,
  ),
  'xai': _AccountKind(
    title: 'xAI / SuperGrok',
    footer: 'Sign in with another SuperGrok subscription.',
    signIn: _SignIn.deviceCode,
  ),
  'claude-code': _AccountKind(
    title: 'Claude Code',
    footer: 'Run claude setup-token on a machine signed in to the other '
        'subscription and paste the token.',
    signIn: _SignIn.pasteToken,
    mainRemovable: false,
    pasteTitle: 'Add Claude Code account',
    pastePromptHint: 'Token from claude setup-token',
    pasteFieldHint: 'sk-ant-…',
    pasteEmptyError: 'Paste the token from claude setup-token.',
  ),
  'devin': _AccountKind(
    title: 'Devin',
    footer: 'Sign in to each Devin account from here. The Devin CLI login on '
        'this machine, if any, shows as main.',
    signIn: _SignIn.linkAndCode,
    mainRemovable: false,
    allowPasteFallback: true,
    pasteTitle: 'Add Devin account',
    pastePromptHint: 'windsurf_api_key or credentials.toml',
    pasteFieldHint: 'windsurf_api_key or credentials.toml',
    pasteEmptyError: 'Paste the windsurf_api_key from credentials.toml.',
  ),
};

String accountProviderTitle(String provider) =>
    _kinds[provider]?.title ?? provider;

/// One meter per distinct usage window. Providers sometimes report the same
/// window twice (Devin), so equal label and percent collapse to one; equal
/// labels with different lengths are named by their real length.
List<({String label, RateWindow window})> _usageWindows(AccountUsage? usage) {
  final all = [
    if (usage?.primary != null) usage!.primary!,
    if (usage?.secondary != null) usage!.secondary!,
  ];
  String name(RateWindow r) => switch (limitWindowLabel(r)) {
        '5h' => '5 hours',
        '7d' => 'Week',
        '30d' => 'Month',
        final other => other,
      };
  String span(RateWindow r) {
    final m = r.windowMinutes;
    if (m >= 1440 && m % 1440 == 0) return '${m ~/ 1440} days';
    if (m >= 60 && m % 60 == 0) return '${m ~/ 60} hours';
    return m > 0 ? '$m min' : name(r);
  }

  if (all.length == 2 && name(all[0]) == name(all[1])) {
    if (all[0].windowMinutes != all[1].windowMinutes) {
      return [for (final r in all) (label: span(r), window: r)];
    }
    if (all[0].usedPercent.round() == all[1].usedPercent.round()) {
      return [(label: name(all[0]), window: all[0])];
    }
  }
  return [for (final r in all) (label: name(r), window: r)];
}

/// "Back in 31m" from the relative part of [rateResetLabel].
String _backIn(int limitedUntil) {
  final rel = rateResetLabel(limitedUntil)?.split(' · ').first;
  if (rel == null) return 'Limit reached';
  final when = rel.replaceFirst('resets ', '');
  return when == 'in 0m' ? 'Back in a moment' : 'Back $when';
}

/// One usage window: label, rounded track, percent.
class _UsageMeter extends StatelessWidget {
  const _UsageMeter({required this.label, required this.percent});
  final String label;
  final double percent;

  @override
  Widget build(BuildContext context) {
    final p = percent.clamp(0, 100).toDouble();
    final fill = _meterFill(p);
    final style = sans(kMobile ? 13 : 12, color: AppColors.fg3);
    final name = Text(label, style: style);
    final used = Text('${p.round()}%',
        textAlign: TextAlign.right,
        style: style
            .copyWith(fontFeatures: const [FontFeature.tabularFigures()]));
    final bar = ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
            value: p / 100,
            minHeight: kMobile ? 6 : 4,
            backgroundColor: AppColors.surface3,
            color: fill));
    if (largeDesktopText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [Expanded(child: name), const SizedBox(width: 8), used]),
        const SizedBox(height: 4),
        bar,
      ]);
    }
    return Row(children: [
      SizedBox(width: 56, child: name),
      Expanded(child: bar),
      SizedBox(width: 48, child: used),
    ]);
  }
}

/// Name on the left, state on the right.
Widget _accountTop(String name, Account account) {
  final limited = account.limitedUntil;
  return Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(children: [
      Expanded(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              // Desktop rows title at 13.5 like every other settings row.
              style: kMobile
                  ? sans(17, color: AppColors.fg1)
                  : sans(13.5, weight: W.label, color: AppColors.fg1))),
      if (limited != null || account.active) ...[
        const SizedBox(width: 12),
        if (limited == null && !kMobile)
          const Tag('In use', tone: Tone.ok, dot: true)
        else
          Text(limited != null ? _backIn(limited) : 'In use',
              style: sans(kMobile ? 14 : 12,
                  color:
                      limited != null ? AppColors.danger : AppColors.accent)),
      ] else if (!kMobile && _usageLine(account.usage) != null) ...[
        const SizedBox(width: 12),
        _usageLine(account.usage)!,
      ],
    ]),
  );
}

// One rule for every usage meter: near the limit is danger, never amber
// (amber means the user is needed).
Color _meterFill(double percent) =>
    percent >= 85 ? AppColors.danger : AppColors.accent;

/// "5 hours 8%, week 20%": an account waiting its turn, without the bars.
Widget? _usageLine(AccountUsage? usage) {
  final ws = _usageWindows(usage);
  if (ws.isEmpty) return null;
  final line = [
    for (final w in ws)
      '${w.label} ${w.window.usedPercent.clamp(0, 100).round()}%'
  ].join(', ');
  return Text(line[0] + line.substring(1).toLowerCase(),
      style: sans(12,
          tabular: true,
          color: ws.any((w) => w.window.usedPercent >= 85)
              ? AppColors.danger
              : AppColors.fg3));
}

Widget? _accountMeters(AccountUsage? usage) {
  final ws = _usageWindows(usage);
  if (ws.isEmpty) return null;
  return Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 4),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < ws.length; i++) ...[
        if (i > 0) const SizedBox(height: 8),
        _UsageMeter(label: ws[i].label, percent: ws[i].window.usedPercent),
      ],
    ]),
  );
}

class AccountsScreen extends StatefulWidget {
  const AccountsScreen(
      {super.key,
      required this.client,
      this.embedded = false,
      this.onBack,
      this.launchExternal});
  final DaemonClient client;
  final bool embedded;
  final VoidCallback? onBack;
  final Future<void> Function(Uri uri)? launchExternal;

  @override
  State<AccountsScreen> createState() => AccountsScreenState();
}

class AccountsScreenState extends State<AccountsScreen>
    with SettingsDraft, SettingsSaves {
  Map<String, List<Account>> _accounts = {};
  Object? _error;
  bool _loading = true;
  bool _busy = false;
  Timer? _poll;
  bool _showApiKeys = false;
  String? _selectedKey;
  String? _addProvider;
  bool _pasteKey = false;
  bool _renaming = false;
  ({
    String provider,
    String id,
    String label,
    Map<String, dynamic> result
  })? _pendingSignIn;
  String? _removingAccount;
  final _nameField = TextEditingController();
  final _tokenFocus = FocusNode();
  final _codeFocus = FocusNode();
  String _nameWas = '';

  @override
  bool get draftDirty {
    if (kMobile) return false;
    if (_addProvider != null) {
      return _token.text.isNotEmpty || _label.text.isNotEmpty;
    }
    if (_pendingSignIn != null) return _code.text.isNotEmpty;
    return _renaming && _nameField.text.trim() != _nameWas;
  }

  @override
  void discardDraft() {
    _token.clear();
    _label.clear();
    _code.clear();
    setState(() => _renaming = false);
  }
  final _token = TextEditingController();
  final _label = TextEditingController();
  final _code = TextEditingController();
  String? _addError;

  static final List<String> _providers = List.unmodifiable(_kinds.keys);

  Iterable<String> get _displayProviders => [
        ..._providers,
        for (final p in _accounts.keys)
          if (!_kinds.containsKey(p)) p,
      ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _nameField.dispose();
    _tokenFocus.dispose();
    _codeFocus.dispose();
    _token.dispose();
    _label.dispose();
    _code.dispose();
    super.dispose();
  }

  Uri? _parseUri(Object? raw) {
    final s = '${raw ?? ''}'.trim();
    return s.isEmpty ? null : Uri.tryParse(s);
  }

  Future<void> _openExternal(Uri uri) async {
    try {
      if (widget.launchExternal != null) {
        await widget.launchExternal!(uri);
      } else {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final accounts = await widget.client.getAccounts();
      if (mounted) {
        setState(() {
          _accounts = accounts;
          _error = null;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _apply(
      Future<Map<String, dynamic>> Function() action, String provider) async {
    final result = await action();
    final listing = result[provider];
    if (listing is List) {
      final updated = Map<String, List<Account>>.from(_accounts);
      updated[provider] = listing
          .map((a) => Account.fromJson((a as Map).cast<String, dynamic>()))
          .toList();
      if (mounted) setState(() => _accounts = updated);
    } else {
      await _load();
    }
  }

  Future<void> _mutate(
      Future<Map<String, dynamic>> Function() action, String provider,
      {required String row, Object? value}) async {
    if (!kMobile) {
      await saveRow(row, value, () => _apply(action, provider));
      return;
    }
    setState(() => _busy = true);
    try {
      await _apply(action, provider);
    } catch (e) {
      if (mounted) _message(thrownText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) => toast(context, text, danger: true);

  Future<void> _add(String provider) async {
    final kind = _kinds[provider];
    if (kind == null) return;
    final pasted = kind.signIn == _SignIn.pasteToken;
    String? token;
    if (pasted) {
      token = await promptText(context,
          title: kind.pasteTitle ?? 'Add ${kind.title} account',
          hint: kind.pastePromptHint,
          saveLabel: 'Next');
      if (token == null || token.isEmpty || !mounted) return;
    }
    final label = await promptText(context,
        title: 'Name this account', hint: 'Optional', saveLabel: 'Add');
    if (label == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final result =
          await widget.client.addAccount(provider, label: label, token: token);
      if (pasted) {
        await _load();
        return;
      }
      final id = result['id'] as String?;
      if (id == null || !mounted) return;
      if (result['needs_code'] == true || kind.signIn == _SignIn.linkAndCode) {
        final uri = _parseUri(result['verification_uri']);
        if (uri != null) await _openExternal(uri);
        if (!mounted) return;
        setState(() => _busy = false);
        final code = await promptText(context,
            title: 'Paste the ${kind.title} code',
            hint: 'Code from the sign-in page',
            saveLabel: 'Finish');
        if (code == null || code.isEmpty || !mounted) return;
        setState(() => _busy = true);
        await widget.client.completeAccount(provider, id, code,
            label: label.isEmpty ? null : label);
        await _load();
        return;
      }
      await _signIn(provider, id, result);
    } catch (e) {
      if (mounted) _message(thrownText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _watchSignIn(String provider, String id) {
    _poll?.cancel();
    final start = DateTime.now();
    _poll = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (DateTime.now().difference(start) > const Duration(minutes: 10)) {
        timer.cancel();
        return;
      }
      try {
        final accounts = await widget.client.getAccounts();
        if (accounts[provider]!.any((a) => a.id == id)) {
          timer.cancel();
          if (mounted) {
            setState(() {
              _accounts = accounts;
              _pendingSignIn = null;
              _selectedKey = '$provider/$id';
            });
          }
        }
      } catch (_) {}
    });
  }

  Future<void> _signIn(
      String provider, String id, Map<String, dynamic> result) async {
    final uri = _parseUri(result['verification_uri']);
    _watchSignIn(provider, id);
    await showAppSheet<void>(context,
        title: 'Finish sign-in',
        child: Padding(
          padding: EdgeInsets.fromLTRB(0, S.s4, 0, S.s8),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Enter this code on the sign-in page.', style: TS.ui()),
                SizedBox(height: S.s12),
                Container(
                  alignment: Alignment.center,
                  padding: EdgeInsets.symmetric(vertical: S.of(14)),
                  decoration: BoxDecoration(
                      color: AppColors.surface2,
                      borderRadius: BorderRadius.circular(R.card)),
                  child: SelectableText('${result['user_code'] ?? ''}',
                      style: mono(20, color: AppColors.fg1)),
                ),
                SizedBox(height: S.s16),
                if (uri != null)
                  Btn('Open sign-in page',
                      full: true, onTap: () => _openExternal(uri)),
                SizedBox(height: S.s8),
                Btn('Done',
                    full: true,
                    variant: BtnVariant.secondary,
                    onTap: () => Navigator.pop(context)),
              ]),
        ));
  }

  Future<void> _rename(String provider, Account account) async {
    final label = await promptText(context,
        title: 'Rename account', initial: account.label);
    if (label != null && label.isNotEmpty) {
      await _mutate(
          () => widget.client
              .updateAccount(provider, id: account.id, label: label),
          provider,
          row: _saveKey('name', provider, account),
          value: label);
    }
  }

  Future<void> _remove(String provider, Account account) async {
    final yes = await confirmAction(context,
        title: 'Remove account?',
        body:
            'Remove ${account.label.isEmpty ? account.id : account.label} from ${_title(provider)}? Snippet will stop switching to it.',
        confirmLabel: 'Remove');
    if (yes) {
      await _mutate(
          () => widget.client.removeAccount(provider, account.id), provider,
          row: _saveKey('remove', provider, account));
    }
  }

  Future<void> _move(
      String provider, List<Account> accounts, int index, int delta) async {
    final reordered = [...accounts];
    final item = reordered.removeAt(index);
    reordered.insert(index + delta, item);
    await _mutate(
        () => widget.client.updateAccount(provider,
            order: reordered.map((a) => a.id).toList()),
        provider,
        row: _saveKey('order', provider, item));
  }

  // Order alone keeps skipping a limited account, so the daemon also clears its limit.
  Future<void> _makePrimary(
      String provider, List<Account> accounts, int index) async {
    final reordered = [...accounts];
    final item = reordered.removeAt(index);
    reordered.insert(0, item);
    await _mutate(
        () => widget.client.updateAccount(provider,
            order: reordered.map((a) => a.id).toList(),
            id: item.id,
            primary: true),
        provider,
        row: _saveKey('primary', provider, item));
  }

  static bool _canMakePrimary(Account a, int index) =>
      !a.active || index > 0 || a.limitedUntil != null;

  String _title(String provider) => accountProviderTitle(provider);

  // Desktop never shows a whole account id as a name.
  static String _maskedId(Account a) => a.id == 'main'
      ? 'Main account'
      : 'Account ending ${a.id.substring(a.id.length > 4 ? a.id.length - 4 : 0)}';

  bool _canRemove(String provider, Account account) =>
      (_kinds[provider]?.mainRemovable ?? true) || account.id != 'main';

  bool _usesPaste(_AccountKind kind) =>
      kind.signIn == _SignIn.pasteToken ||
      (kind.allowPasteFallback && _pasteKey);

  /// Pick a provider, then sign in. On the phone the menu is a sheet, so
  /// the header's plus can call this without an anchor.
  Future<void> addAccount([BuildContext? anchor]) async {
    if (_busy) return;
    final picked = await showAppMenu<String>(
      context,
      anchor: anchor,
      below: true,
      alignEnd: true,
      minWidth: 240,
      maxWidth: 320,
      title: kMobile ? 'Add account' : null,
      items: [
        for (final e in _kinds.entries)
          appMenuRow<String>(
            value: e.key,
            icon: 'provider:${e.key}',
            label: e.value.title,
            description: e.value.footer,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    if (kMobile) {
      await _add(picked);
    } else {
      _startAdd(picked);
    }
  }

  Widget _addAccountButton() => kMobile
      ? MkActionCluster(actions: [
          MkAction('plus', 'Add account', () => addAccount()),
        ])
      : Builder(
          builder: (anchor) => DeskButton('Add account',
              primary: true, onTap: _busy ? null : () => addAccount(anchor)),
        );

  Iterable<String> get _signedIn => [
        for (final p in _displayProviders)
          if ((_accounts[p] ?? const <Account>[]).isNotEmpty) p
      ];

  Widget _apiKeysGroup() => SettingsGroup(children: [
        SettingsRow(
          key: const ValueKey('accounts-api-keys'),
          label: 'API keys',
          sub: 'Manage Jev and Gemini keys for this machine.',
          icon: 'key-round',
          chevron: true,
          onTap: SettingsChromeScope.breadcrumbOf(context) != null
              ? () => setState(() => _showApiKeys = true)
              : () => openClassifierApiKeys(context, widget.client),
        ),
      ]);

  Widget _mobileAccountStatus(Widget status) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, 0),
            child: _apiKeysGroup(),
          ),
          Expanded(child: status),
        ],
      );

  List<Widget> _groups() => [
        // Hosts without their own header (onBack null) still need the action.
        // On the phone the host's header carries the plus.
        if (widget.onBack == null && !kMobile)
          Align(alignment: Alignment.centerRight, child: _addAccountButton()),
        _apiKeysGroup(),
        for (final provider in _signedIn)
          SettingsGroup(
            header: _title(provider),
            children: [
              for (var i = 0; i < _accounts[provider]!.length; i++)
                _row(provider, _accounts[provider]!, i),
            ],
          ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: kMobile ? S.s4 : 0),
          child: Text(
              'When an account reaches its 5-hour or weekly limit, Snippet moves to the next one in this order.',
              style: TS.meta()),
        ),
      ];

  void _selectKey(String? key) {
    _poll?.cancel();
    setState(() {
      _selectedKey = key;
      _renaming = false;
      _addProvider = null;
      _pasteKey = false;
      _addError = null;
      _pendingSignIn = null;
    });
  }

  void _startAdd(String provider) {
    if (!_kinds.containsKey(provider)) return;
    _poll?.cancel();
    _token.clear();
    _label.clear();
    _code.clear();
    setState(() {
      _addProvider = provider;
      _pasteKey = false;
      _addError = null;
      _pendingSignIn = null;
    });
  }

  void _cancelAdd() => setState(() {
        _addProvider = null;
        _pasteKey = false;
        _addError = null;
      });

  Future<void> _submitAdd() async {
    final provider = _addProvider;
    if (provider == null || _busy) return;
    final kind = _kinds[provider];
    if (kind == null) return;
    final pasted = _usesPaste(kind);
    final token = _token.text.trim();
    if (pasted && token.isEmpty) {
      setState(() => _addError = kind.pasteEmptyError ?? 'Paste a token.');
      _tokenFocus.requestFocus();
      return;
    }
    final label = _label.text.trim();
    setState(() {
      _busy = true;
      _addError = null;
    });
    try {
      final result = await widget.client
          .addAccount(provider, label: label, token: pasted ? token : null);
      if (!mounted) return;
      if (pasted) {
        setState(() {
          _addProvider = null;
          _pasteKey = false;
        });
        await _load();
        return;
      }
      final id = result['id'] as String?;
      final needsCode =
          result['needs_code'] == true || kind.signIn == _SignIn.linkAndCode;
      _code.clear();
      setState(() {
        _addProvider = null;
        _pasteKey = false;
        if (id != null) {
          _pendingSignIn = (
            provider: provider,
            id: id,
            label: label,
            result: result,
          );
        }
      });
      if (id != null) {
        if (needsCode) {
          final uri = _parseUri(result['verification_uri']);
          if (uri != null) unawaited(_openExternal(uri));
        } else {
          _watchSignIn(provider, id);
        }
      }
    } catch (e) {
      if (mounted) setState(() => _addError = thrownText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitComplete(
      ({
        String provider,
        String id,
        String label,
        Map<String, dynamic> result
      }) pending) async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _addError = 'Paste the code from the sign-in page.');
      _codeFocus.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _addError = null;
    });
    try {
      await widget.client.completeAccount(
        pending.provider,
        pending.id,
        code,
        label: pending.label.isEmpty ? null : pending.label,
      );
      if (!mounted) return;
      setState(() {
        _pendingSignIn = null;
        _addProvider = null;
      });
      await _load();
    } catch (e) {
      if (mounted) setState(() => _addError = thrownText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveName(String provider, Account account) async {
    final label = _nameField.text.trim();
    setState(() => _renaming = false);
    if (label.isEmpty || label == account.label) return;
    await _mutate(
        () =>
            widget.client.updateAccount(provider, id: account.id, label: label),
        provider,
        row: _saveKey('name', provider, account),
        value: label);
  }

  static String _saveKey(String what, String provider, Account a) =>
      '$what:$provider/${a.id}';

  Widget _desktop() {
    if (_addProvider != null) return _addPage(_addProvider!);
    final pending = _pendingSignIn;
    if (pending != null) return _signInPage(pending);
    final key = _selectedKey;
    if (key != null) {
      for (final p in _displayProviders) {
        final list = _accounts[p] ?? const <Account>[];
        for (var i = 0; i < list.length; i++) {
          if ('$p/${list[i].id}' == key) return _accountPage(p, list, i);
        }
      }
    }
    return SettingsColumn(children: [
      SettingsHeader(
        title: 'Accounts',
        subtitle: 'Signed-in subscriptions, in failover order',
        actions: [_addAccountButton()],
      ),
      SizedBox(height: S.s8),
      _apiKeysGroup(),
      if (_signedIn.isEmpty)
        SettingsGroup(children: [
          SettingsRow(
              label: 'No signed-in accounts', trailing: _addAccountButton()),
        ]),
      for (final provider in _signedIn)
        SettingsGroup(
          header: _title(provider),
          children: [
            for (final account in _accounts[provider]!)
              _listRow(provider, account),
          ],
        ),
      if (_signedIn.isNotEmpty)
      Padding(
        padding: EdgeInsets.symmetric(horizontal: kMobile ? S.s4 : 0),
        child: Text(
            'When an account reaches its 5-hour or weekly limit, Snippet moves to the next one in this order.',
            style: TS.meta()),
      ),
    ]);
  }

  Widget _listRow(String provider, Account account) {
    final name = account.label.isEmpty ? _maskedId(account) : account.label;
    return SettingsRow(
      label: name,
      labelWidget: _accountTop(name, account),
      subWidget: kMobile || account.active
          ? _accountMeters(account.usage)
          : null,
      onTap: () => _selectKey('$provider/${account.id}'),
    );
  }

  Widget _backTo(String label, VoidCallback onTap) =>
      SettingsBack(label, onTap: onTap);

  Widget _addPage(String provider) {
    final kind = _kinds[provider];
    if (kind == null) return const SizedBox.shrink();
    final pasted = _usesPaste(kind);
    final fields = <Widget>[
      SettingsGroup(
        footer: _addError == null ? kind.footer : shownError(_addError!),
        children: [
          if (pasted)
            SettingsRow(
              label: 'Token',
              sub: kind.pasteEmptyError,
              trailing: SettingsField(
                  controller: _token,
                  focusNode: _tokenFocus,
                  hint: kind.pasteFieldHint,
                  mono: true,
                  obscure: true,
                  width: 240),
            ),
          SettingsRow(
            label: 'Name',
            sub: 'Optional. Shown in the account list.',
            trailing: SettingsField(
                controller: _label, hint: 'Work, Personal…', width: 240),
          ),
        ],
      ),
      if (kind.allowPasteFallback)
        Align(
          alignment: Alignment.centerLeft,
          child: Btn(
            _pasteKey ? 'Use browser sign-in instead' : 'Paste a key instead',
            variant: BtnVariant.ghost,
            small: true,
            disabled: _busy,
            onTap: () => setState(() {
              _pasteKey = !_pasteKey;
              _addError = null;
            }),
          ),
        ),
    ];
    final actionLabel = pasted ? 'Add account' : 'Sign in';
    if (SettingsChromeScope.of(context)) {
      return SettingsNestedPage(
        parent: 'Accounts',
        title: 'Add ${kind.title} account',
        onBack: _cancelAdd,
        footerRight: Row(mainAxisSize: MainAxisSize.min, children: [
          Btn('Cancel',
              small: true, variant: BtnVariant.ghost, onTap: _cancelAdd),
          const SizedBox(width: 8),
          Btn(actionLabel, small: true, busy: _busy, onTap: _submitAdd),
        ]),
        children: fields,
      );
    }
    return SettingsColumn(children: [
      SettingsHeader(
        back: _backTo('Accounts', _cancelAdd),
        title: 'Add ${kind.title} account',
        actions: [
          Btn(actionLabel, small: true, busy: _busy, onTap: _submitAdd),
        ],
      ),
      SizedBox(height: S.s8),
      ...fields,
    ]);
  }

  Widget _signInPage(
      ({
        String provider,
        String id,
        String label,
        Map<String, dynamic> result
      }) pending) {
    final uri = _parseUri(pending.result['verification_uri']);
    final needsCode = pending.result['needs_code'] == true ||
        _kinds[pending.provider]?.signIn == _SignIn.linkAndCode;
    void cancelSignIn() {
      _poll?.cancel();
      setState(() {
        _pendingSignIn = null;
        _addError = null;
      });
    }

    final group = SettingsGroup(
      footer: needsCode
          ? (_addError == null ? null : shownError(_addError!))
          : 'Snippet picks the account up once you finish.',
      children: [
        if (needsCode && uri != null)
          SettingsRow(
            label: 'Sign-in page',
            sub: '$uri',
            trailing: Btn('Open sign-in page',
                variant: BtnVariant.surface,
                small: true,
                onTap: () => _openExternal(uri)),
          ),
        if (needsCode)
          SettingsRow(
            label: 'Code',
            sub: 'Paste the code from the sign-in page.',
            trailing: SettingsField(
                controller: _code,
                focusNode: _codeFocus,
                hint: 'Code from the sign-in page',
                mono: true,
                width: 240,
                onSubmitted: (_) => _submitComplete(pending)),
          )
        else
          SettingsRow(
            label: 'Code',
            sub: 'Enter this code on the sign-in page.',
            trailing: SelectableText('${pending.result['user_code'] ?? ''}',
                style: mono(16, color: AppColors.fg1)),
          ),
      ],
    );
    if (SettingsChromeScope.of(context)) {
      return SettingsNestedPage(
        parent: 'Accounts',
        title: 'Finish sign-in',
        onBack: cancelSignIn,
        footerLeft: Text(
            '${_title(pending.provider)} · waiting for the sign-in page',
            style: sans(11.5, color: AppColors.fg3)),
        footerRight: Row(mainAxisSize: MainAxisSize.min, children: [
          Btn('Cancel',
              small: true, variant: BtnVariant.ghost, onTap: cancelSignIn),
          if (uri != null && !needsCode) ...[
            const SizedBox(width: 8),
            Btn('Open sign-in page',
                small: true, onTap: () => _openExternal(uri)),
          ],
          if (needsCode) ...[
            const SizedBox(width: 8),
            Btn('Finish', busy: _busy,
                small: true,
                onTap: () => _submitComplete(pending)),
          ],
        ]),
        children: [group],
      );
    }
    return SettingsColumn(children: [
      SettingsHeader(
        back: _backTo('Accounts', cancelSignIn),
        title: 'Finish sign-in',
        subtitle: '${_title(pending.provider)} · waiting for the sign-in page',
        actions: [
          if (uri != null && !needsCode)
            Btn('Open sign-in page',
                small: true, onTap: () => _openExternal(uri)),
          if (needsCode)
            Btn('Finish', busy: _busy,
                small: true,
                onTap: () => _submitComplete(pending)),
        ],
      ),
      SizedBox(height: S.s8),
      group,
    ]);
  }

  Widget _accountPage(String provider, List<Account> accounts, int index) {
    final account = accounts[index];
    final name = account.label.isEmpty ? _maskedId(account) : account.label;
    final canRemove = _canRemove(provider, account);
    final limited = account.limitedUntil;
    final limitedLabel = limited == null ? null : rateResetLabel(limited);
    final usage = account.usage;
    final reorder = Row(mainAxisSize: MainAxisSize.min, children: [
      if (index > 0)
        IconBtn('chevron-up',
            size: 28,
            iconSize: 15,
            tooltip: 'Move up',
            onTap: _busy ? null : () => _move(provider, accounts, index, -1)),
      if (index < accounts.length - 1)
        IconBtn('chevron-down',
            size: 28,
            iconSize: 15,
            tooltip: 'Move down',
            onTap: _busy ? null : () => _move(provider, accounts, index, 1)),
    ]);
    String on(String what) => _saveKey(what, provider, account);
    final shownName = shownValue(on('name'), account.label);
    final detailBody = <Widget>[
      savedRow(on('order'), const SizedBox.shrink(),
          failed: "Couldn't move this account"),
      SettingsGroup(children: [
        savedRow(on('name'), SettingsRow(
          label: 'Name',
          trailing: _renaming
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  SettingsField(controller: _nameField, width: 200),
                  SizedBox(width: S.s8),
                  Btn('Save',
                      small: true,
                      disabled: _busy,
                      onTap: () => _saveName(provider, account)),
                  SizedBox(width: S.s8),
                  Btn('Cancel',
                      variant: BtnVariant.surface,
                      small: true,
                      onTap: () => setState(() => _renaming = false)),
                ])
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(shownName.isEmpty ? _maskedId(account) : shownName,
                      style: sans(13, color: AppColors.fg2)),
                  SizedBox(width: S.s12),
                  Btn('Rename', variant: BtnVariant.surface, small: true,
                      onTap: () {
                    _nameWas = _nameField.text = account.label;
                    setState(() => _renaming = true);
                  }),
                ]),
        )),
        // In the dialog the identity strip already carries status and id.
        if (!SettingsChromeScope.of(context) || limitedLabel != null)
          SettingsRow(
            label: 'Status',
            sub: limitedLabel == null ? null : 'Limit reached, $limitedLabel',
            trailing: Tag(account.active ? 'In use' : 'Standby',
                tone: account.active ? Tone.ok : Tone.neutral,
                dot: account.active),
          ),
        if (_canMakePrimary(account, index))
          savedRow(on('primary'), SettingsRow(
            label: 'Make primary',
            sub: limited != null
                ? 'Use this account now, even though its limit was reached.'
                : 'Move this account to the top and use it now.',
            trailing: Btn('Make primary',
                variant: BtnVariant.surface,
                small: true,
                disabled: _busy,
                onTap: () => _makePrimary(provider, accounts, index)),
          )),
        if (usage?.primary != null || usage?.secondary != null)
          SettingsRow(
            label: 'Usage',
            labelWidget: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Usage', style: sans(13, color: AppColors.fg1)),
                  if (usage?.primary != null)
                    _meter(limitWindowLabel(usage!.primary!), usage.primary!),
                  if (usage?.secondary != null)
                    _meter(
                        limitWindowLabel(usage!.secondary!), usage.secondary!),
                ]),
          ),
        if (!SettingsChromeScope.of(context))
          SettingsRow(
            label: 'Identifier',
            trailing: Text(account.id, style: mono(13, color: AppColors.fg2)),
          ),
      ]),
      savedRow(on('remove'), const SizedBox.shrink(),
          failed: "Couldn't remove $name"),
      if (canRemove && _removingAccount == '$provider/${account.id}')
        SettingsGroup(children: [
          InlineConfirmStrip(
            title: 'Remove $name?',
            body:
                'Snippet will stop switching to it from ${_title(provider)}.',
            onCancel: () {
              if (mounted) setState(() => _removingAccount = null);
            },
            onConfirm: () async {
              setState(() => _removingAccount = null);
              await _mutate(
                  () => widget.client.removeAccount(provider, account.id),
                  provider,
                  row: _saveKey('remove', provider, account));
            },
          ),
        ])
      else if (canRemove && !SettingsChromeScope.of(context))
        SettingsGroup(children: [
          SettingsRow(
            label: 'Remove account',
            danger: true,
            onTap: _busy
                ? null
                : () => setState(
                    () => _removingAccount = '$provider/${account.id}'),
          ),
        ]),
    ];
    if (SettingsChromeScope.of(context)) {
      return SettingsNestedPage(
        parent: 'Accounts',
        title: name,
        onBack: () => _selectKey(null),
        identity: SettingsIdentityStrip(
          leading: ProviderLogo(provider, size: 16),
          title: name,
          badge: Tag(account.active ? 'In use' : 'Standby',
              tone: account.active ? Tone.ok : Tone.neutral,
              dot: account.active),
          subtitle: account.label.isEmpty
              ? _title(provider)
              : '${_title(provider)} · ${_maskedId(account)}',
          trailing: (index > 0 || index < accounts.length - 1) ? reorder : null,
        ),
        footerLeft: canRemove && _removingAccount != '$provider/${account.id}'
            ? Btn('Remove account',
                small: true,
                variant: BtnVariant.danger,
                disabled: _busy,
                onTap: () => setState(
                    () => _removingAccount = '$provider/${account.id}'))
            : null,
        footerRight: Btn('Done',
            small: true,
            variant: BtnVariant.secondary,
            onTap: () => leaveDraft(() => _selectKey(null))),
        children: detailBody,
      );
    }
    return SettingsColumn(children: [
      SettingsHeader(
        back: _backTo('Accounts', () => _selectKey(null)),
        title: name,
        subtitle: _title(provider),
        actions: [reorder],
      ),
      SizedBox(height: S.s8),
      ...detailBody,
    ]);
  }

  Widget _row(String provider, List<Account> accounts, int index) {
    final account = accounts[index];
    final name = account.label.isEmpty ? account.id : account.label;
    final canRemove = _canRemove(provider, account);
    return Builder(
        builder: (anchor) => SettingsRow(
              label: name,
              labelWidget: _accountTop(name, account),
              subWidget: kMobile || account.active
                  ? _accountMeters(account.usage)
                  : null,
              // The row is the menu: order, rename and remove.
              onTap: _busy
                  ? null
                  : () async {
                      final choice = await showAnchoredMenu<String>(context,
                          anchor: anchor,
                          title:
                              '$name, ${index == 0 ? 'primary' : 'fallback $index'}',
                          sections: [
                            AnchoredMenuSection(items: [
                              if (_canMakePrimary(account, index))
                                const AnchoredMenuItem(
                                    value: 'primary',
                                    label: 'Make primary',
                                    icon: 'star'),
                              AnchoredMenuItem(
                                  value: 'up',
                                  label: 'Move up',
                                  icon: 'chevron-up',
                                  enabled: index > 0,
                                  detail: index > 0 ? null : 'Already first'),
                              AnchoredMenuItem(
                                  value: 'down',
                                  label: 'Move down',
                                  icon: 'chevron-down',
                                  enabled: index < accounts.length - 1,
                                  detail: index < accounts.length - 1
                                      ? null
                                      : 'Already last'),
                              const AnchoredMenuItem(
                                  value: 'rename',
                                  label: 'Rename',
                                  icon: 'edit'),
                            ]),
                            if (canRemove)
                              const AnchoredMenuSection(danger: true, items: [
                                AnchoredMenuItem(
                                    value: 'remove',
                                    label: 'Remove',
                                    icon: 'trash'),
                              ]),
                          ]);
                      if (choice == null || !mounted) return;
                      // The list can reload while the menu is open.
                      final now = _accounts[provider] ?? const <Account>[];
                      final at = now.indexWhere((a) => a.id == account.id);
                      if (at < 0) {
                        _message('That account is no longer here');
                        return;
                      }
                      switch (choice) {
                        case 'primary':
                          await _makePrimary(provider, now, at);
                        case 'up' when at > 0:
                          await _move(provider, now, at, -1);
                        case 'down' when at < now.length - 1:
                          await _move(provider, now, at, 1);
                        case 'rename':
                          await _rename(provider, now[at]);
                        case 'remove':
                          await _remove(provider, now[at]);
                      }
                    },
            ));
  }

  Widget _meter(String label, RateWindow rate) {
    final percent = rate.usedPercent.clamp(0, 100).toDouble();
    final reset = rateResetLabel(rate.resetsAt)?.split(' · ').first;
    return Padding(
        padding: EdgeInsets.only(top: S.s8),
        child: Row(children: [
          SizedBox(width: 40, child: Text(label, style: TS.caption())),
          Expanded(
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(R.of(3)),
                  child: LinearProgressIndicator(
                      value: percent / 100,
                      minHeight: 4,
                      backgroundColor: AppColors.surface3,
                      color: _meterFill(percent)))),
          SizedBox(width: S.s8),
          SizedBox(
              width: 34,
              child: Text('${percent.round()}%',
                  textAlign: TextAlign.right,
                  style: sans(12, color: AppColors.fg2))),
          SizedBox(
              width: kMobile ? 104 : 120,
              child: Padding(
                  padding: EdgeInsets.only(left: S.s8),
                  child: Text(reset ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TS.caption())))
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (!kMobile) {
      if (_showApiKeys) {
        return SettingsNestedPage(
          parent: 'Accounts',
          title: 'API keys',
          onBack: () => setState(() => _showApiKeys = false),
          children: [ClassifierSettings(client: widget.client)],
        );
      }
      if (_loading && _accounts.isEmpty) {
        body = SettingsColumn(children: [
          SettingsHeader(
            title: 'Accounts',
            subtitle: 'Signed-in providers and their usage limits.',
          ),
          SizedBox(height: S.s8),
          _apiKeysGroup(),
          const SettingsGroup(
              children: [SettingsRow(label: 'Loading accounts…')]),
        ]);
      } else if (_error != null && _accounts.isEmpty) {
        body = SettingsColumn(children: [
          const SettingsHeader(
            title: 'Accounts',
            subtitle: 'Signed-in providers and their usage limits.',
          ),
          SizedBox(height: S.s8),
          _apiKeysGroup(),
          SettingsGroup(children: [
            SettingsFailed("Couldn't load accounts",
                error: _error, onRetry: _load),
          ]),
        ]);
      } else {
        body = _desktop();
      }
    } else if (_loading) {
      body = _mobileAccountStatus(const ListSkeleton());
    } else if (_error != null && _accounts.isEmpty) {
      body = _mobileAccountStatus(EmptyState(
        icon: 'alert-triangle',
        title: "Couldn't load accounts",
        body: thrownText(_error!),
        action: Btn('Retry', small: true, onTap: _load),
      ));
    } else {
      body = ListView(
        padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, S.s40),
        children: _groups(),
      );
    }
    final child = kMobile ? CardGroupScope(child: body) : body;
    if (widget.embedded && widget.onBack != null) {
      if (kMobile) {
        return MkPage(
          title: 'Accounts',
          compact: true,
          onBack: widget.onBack,
          bottomClearance: false,
          headerTrailing: _addAccountButton(),
          slivers: [SliverFillRemaining(child: child)],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NavBackRow(title: 'Accounts', onBack: widget.onBack!),
          Expanded(child: child),
        ],
      );
    }
    return child;
  }
}
