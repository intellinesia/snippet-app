const vaultRuleProviders = <String, String>{
  'local': 'Local match',
  'jev': 'JEV',
  'google': 'Google',
};

const liveVaultProviders = {'jev': 'Jev', 'google': 'Gemini'};

/// A daemon-enforced destination, never a free-form host supplied by the user.
const vaultRuntimeServices = {
  'apify': ('Apify', 'api.apify.com', 'the status of the latest Apify run'),
};

class VaultRuntimeBinding {
  const VaultRuntimeBinding(this.provider, this.service);
  final String provider, service;
  factory VaultRuntimeBinding.fromJson(Map<String, dynamic> j) {
    if (!liveVaultProviders.containsKey(j['provider']) ||
        !vaultRuntimeServices.containsKey(j['service'])) {
      throw const FormatException('Unsupported Vault runtime binding');
    }
    return VaultRuntimeBinding(j['provider'] as String, j['service'] as String);
  }
}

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

class VaultLiveScope {
  const VaultLiveScope(this.provider, this.agent, this.repository);
  final String provider, agent, repository;

  factory VaultLiveScope.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'],
        agent = json['agent'],
        repo = json['repository'];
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

class VaultRuleDocument {
  const VaultRuleDocument(
    this.name,
    this.revision,
    this.rules,
    this.providers, {
    this.liveSupported = false,
    this.runtimeSupported = false,
    this.runtimeServices = const [],
    this.runtime,
    this.vaultLiveEnabled,
    this.liveProviders = const [],
    this.live,
  });
  final String name, revision;
  final List<String> rules;
  final List<String> providers;
  final bool liveSupported, runtimeSupported;
  final VaultRuntimeBinding? runtime;
  final List<String> runtimeServices;
  final bool? vaultLiveEnabled;
  final List<String> liveProviders;
  final VaultLiveScope? live;
  factory VaultRuleDocument.fromJson(String expected, Map<String, dynamic> j) {
    final live = j['live'] == null
        ? null
        : VaultLiveScope.fromJson(j['live'] as Map<String, dynamic>);
    final supports = j['live_supported'] == true;
    final hasRuntime = j['runtime_supported'] == true;
    final services = hasRuntime
        ? (j['runtime_services'] as List)
              .whereType<String>()
              .where(vaultRuntimeServices.containsKey)
              .toSet()
              .toList()
        : const <String>[];
    final runtime = j['runtime'] == null
        ? null
        : VaultRuntimeBinding.fromJson(j['runtime'] as Map<String, dynamic>);
    if (j['name'] != expected ||
        (runtime != null &&
            (live != null ||
                !(j['rules'] is List && (j['rules'] as List).isNotEmpty) ||
                !hasRuntime ||
                !services.contains(runtime.service))) ||
        (live != null && !supports) ||
        j['mode'] !=
            (runtime != null
                ? 'runtime_rules'
                : live == null
                ? 'preview_only'
                : 'scoped_live') ||
        (j['revision'] as String).isEmpty) {
      throw const FormatException('Unsupported vault rule document');
    }
    return VaultRuleDocument(
      expected,
      j['revision'] as String,
      (j['rules'] as List).cast<String>(),
      (j['providers'] as List)
          .whereType<String>()
          .where(vaultRuleProviders.containsKey)
          .toList(),
      liveSupported: supports,
      runtimeSupported: hasRuntime,
      runtimeServices: services,
      runtime: runtime,
      vaultLiveEnabled: j['vault_live_enabled'] as bool?,
      liveProviders: supports || hasRuntime
          ? (j['live_providers'] as List)
                .whereType<String>()
                .where(liveVaultProviders.containsKey)
                .toSet()
                .toList()
          : const [],
      live: live,
    );
  }
}

class VaultRuleConflict implements Exception {
  const VaultRuleConflict();
}
