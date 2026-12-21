const liveVaultProviders = {'jev': 'Jev', 'google': 'Gemini'};

class VaultLiveControl {
  const VaultLiveControl(this.enabled, this.revision);
  final bool enabled;
  final String revision;

  factory VaultLiveControl.fromJson(Map<String, dynamic> j) {
    final enabled = j['enabled'], revision = j['revision'];
    if (enabled is! bool || revision is! String || revision.isEmpty) {
      throw const FormatException('Invalid Vault live approvals status');
    }
    return VaultLiveControl(enabled, revision);
  }
}

/// An existing, limited GitHub grant. The app can display or revoke it.
class VaultLiveScope {
  const VaultLiveScope(this.provider, this.agent, this.repository);
  final String provider, agent, repository;

  factory VaultLiveScope.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'], agent = json['agent'];
    final repo = json['repository'];
    if (!liveVaultProviders.containsKey(provider) ||
        agent is! String ||
        agent.isEmpty ||
        repo is! String ||
        repo.isEmpty) {
      throw const FormatException('Unrecognized live approval scope');
    }
    return VaultLiveScope(provider as String, agent, repo);
  }
}

/// One owner-selected destination for a daemon-owned, status-only HTTPS GET.
class VaultRuleEvaluation {
  const VaultRuleEvaluation(this.provider, this.url);
  final String provider, url;

  factory VaultRuleEvaluation.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'], url = json['url'];
    if (!liveVaultProviders.containsKey(provider) ||
        url is! String ||
        !validVaultHttpsUrl(url) ||
        json['share_context'] != true) {
      throw const FormatException('Unrecognized Vault rule scope');
    }
    return VaultRuleEvaluation(provider as String, url);
  }
}

final _vaultTarget = RegExp(r'^https://([a-z0-9.-]+)(/[A-Za-z0-9/._~-]*)$');
final _vaultHostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$');
final _vaultDomainLetter = RegExp('[a-z]');

/// Syntactic feedback only. The daemon independently checks the exact URL
/// and verifies and pins public addresses before ever using the credential.
bool validVaultHttpsUrl(String value) {
  if (value.length > 512) return false;
  final match = _vaultTarget.firstMatch(value);
  if (match == null || match.end != value.length) return false;
  final host = match[1]!, path = match[2]!;
  final labels = host.split('.');
  return host.length <= 253 &&
      labels.length > 1 &&
      _vaultDomainLetter.hasMatch(labels.last) &&
      labels.every((l) => l.length <= 63 && _vaultHostLabel.hasMatch(l)) &&
      !path.contains('//') &&
      !path.split('/').any((part) => part == '.' || part == '..');
}

class VaultRuleDocument {
  const VaultRuleDocument(
    this.name,
    this.revision,
    this.rules, {
    this.policySupported = false,
    this.vaultLiveEnabled,
    this.liveProviders = const [],
    this.live,
    this.evaluation,
  });

  final String name, revision;
  final List<String> rules;
  final bool policySupported;
  final bool? vaultLiveEnabled;
  final List<String> liveProviders;
  final VaultLiveScope? live;
  final VaultRuleEvaluation? evaluation;

  factory VaultRuleDocument.fromJson(String expected, Map<String, dynamic> j) {
    final legacy = j['live'];
    final grant = j['evaluation'];
    final rules = j['rules'], revision = j['revision'];
    final gate = j['vault_live_enabled'];
    final policy = j['policy_supported'] == true;
    if (j['name'] != expected ||
        revision is! String ||
        revision.isEmpty ||
        rules is! List ||
        rules.any((rule) => rule is! String) ||
        (gate != null && gate is! bool) ||
        (legacy != null && (legacy is! Map || j['live_supported'] != true)) ||
        (grant != null && (grant is! Map || !policy || legacy != null)) ||
        (policy && !j.containsKey('evaluation')) ||
        (grant != null && rules.isEmpty) ||
        j['mode'] !=
            (grant != null
                ? 'evaluated'
                : legacy != null
                    ? 'scoped_live'
                    : 'preview_only')) {
      throw const FormatException('Unsupported Vault rule document');
    }
    return VaultRuleDocument(
      expected,
      revision,
      List<String>.unmodifiable(rules.cast<String>()),
      policySupported: policy,
      vaultLiveEnabled: gate as bool?,
      liveProviders: List<String>.unmodifiable(
        (j['live_providers'] as List? ?? const [])
            .whereType<String>()
            .where(liveVaultProviders.containsKey)
            .toSet(),
      ),
      live: legacy == null
          ? null
          : VaultLiveScope.fromJson(Map<String, dynamic>.from(legacy as Map)),
      evaluation: grant == null
          ? null
          : VaultRuleEvaluation.fromJson(
              Map<String, dynamic>.from(grant as Map)),
    );
  }
}

class VaultRuleConflict implements Exception {
  const VaultRuleConflict();
}

/// The daemon rejected input before changing authority. Details aren't echoed.
class VaultRuleRejected implements Exception {
  const VaultRuleRejected();
}
