import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';

/// What a session's or agent's profile shows as its mark.
typedef ProfileLook = ({
  /// The provider to draw, or null while the profiles are still being read.
  String? provider,

  /// The profile is no longer set up; [provider] is then only what its name
  /// suggests.
  bool gone,

  /// The words a screen reader says for it.
  String spoken,
});

/// Each machine's profiles and their providers, in one place for every
/// mark that shows which model a session or agent runs on: the session
/// list, tabs, headers and panels. A profile is drawn with its provider's
/// mark whatever the profile is called, so "artex" on an
/// Anthropic-compatible provider shows the Anthropic mark.
///
/// Every read of a machine's config updates it, a change to a profile reads
/// again, and a profile name it hasn't seen (made since, perhaps on another
/// device) has it read again, at most every [_again].
class ProfileMarks extends ChangeNotifier {
  ProfileMarks._();
  static final instance = ProfileMarks._();

  static const _again = Duration(seconds: 30);

  /// The clock, which tests move.
  @visibleForTesting
  DateTime Function() now = DateTime.now;

  /// Whether [baseUrl]'s profiles are being read now.
  bool reading(String? baseUrl) => _reading.containsKey(baseUrl);

  final _known = <String,
      ({Map<String, String> providers, String? active, DateTime at})>{};
  final _reading = <String, Future<void>>{};
  final _stale = <String>{};
  final _failed = <String, DateTime>{};

  /// Drops everything read; for tests.
  void forget() {
    _known.clear();
    _reading.clear();
    _stale.clear();
    _failed.clear();
    now = DateTime.now;
  }

  /// Whether [baseUrl]'s profiles have been read.
  bool has(String? baseUrl) => baseUrl != null && _known.containsKey(baseUrl);

  /// Profile name to provider for [baseUrl]; empty until read.
  Map<String, String> providersFor(String? baseUrl) =>
      _known[baseUrl]?.providers ?? const {};

  /// Takes [cfg] as [baseUrl]'s profiles now.
  void remember(String baseUrl, ServerConfig cfg) {
    final providers = {for (final p in cfg.profiles) p.name: p.provider};
    final active =
        cfg.active ?? cfg.profiles.where((p) => p.active).firstOrNull?.name;
    final was = _known[baseUrl];
    _known[baseUrl] = (providers: providers, active: active, at: now());
    _stale.remove(baseUrl);
    if (was == null ||
        was.active != active ||
        !mapEquals(was.providers, providers)) {
      notifyListeners();
    }
  }

  /// A profile changed on [client]: read its profiles again if anything
  /// shows them.
  void changed(DaemonClient client) {
    if (!_known.containsKey(client.baseUrl)) return;
    _stale.add(client.baseUrl);
    if (hasListeners) _read(client);
  }

  /// Reads [client]'s profiles when they haven't been read, when a profile
  /// changed, or when [profile] is a name the last read didn't have.
  void want(DaemonClient? client, [String? profile]) {
    if (client == null) return;
    final k = _known[client.baseUrl];
    final name = profile?.trim() ?? '';
    final failed = _failed[client.baseUrl];
    if (failed != null && now().difference(failed) < _again) return;
    if (k == null || _stale.contains(client.baseUrl)) {
      _read(client);
    } else if (name.isNotEmpty &&
        !k.providers.containsKey(name) &&
        now().difference(k.at) > _again) {
      _read(client, fresh: true);
    }
  }

  void _read(DaemonClient client, {bool fresh = false}) {
    final url = client.baseUrl;
    if (_reading.containsKey(url)) return;
    _reading[url] = () async {
      try {
        remember(url, await client.getConfig(force: fresh || _stale.contains(url)));
        _failed.remove(url);
      } catch (_) {
        // Tried; the next want tries again after a while.
        _failed[url] = now();
      } finally {
        _reading.remove(url);
      }
    }();
  }

  /// What [baseUrl] shows for [profile]. No profile means the machine's
  /// default. Until the profiles are read there is no provider, so nothing
  /// is drawn rather than a guess that changes a moment later.
  ProfileLook look(String? baseUrl, String? profile) {
    final name = profile?.trim() ?? '';
    final k = baseUrl == null ? null : _known[baseUrl];
    if (k == null) {
      return (
        provider: null,
        gone: false,
        spoken: name.isEmpty ? 'Default profile' : name
      );
    }
    if (name.isEmpty) {
      final active = k.active;
      return (
        provider: active == null ? null : k.providers[active],
        gone: false,
        spoken: 'Default profile${active == null ? '' : ', $active'}'
      );
    }
    final provider = k.providers[name];
    if (provider != null) return (provider: provider, gone: false, spoken: name);
    return (provider: name, gone: true, spoken: '$name, no longer set up');
  }
}
