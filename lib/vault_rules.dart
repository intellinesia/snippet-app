/// A Vault rule describes a hypothetical use, never the value of a secret.
const vaultRuleIntents = <String, String>{
  'read_status': 'Read staging deployment status.',
  'deploy_staging': 'Deploy the service to staging.',
  'publish_release': 'Publish a production release.',
};
const vaultRuleProviders = <String, String>{
  'local': 'Local match',
  'jev': 'JEV',
  'google': 'Google',
};

class VaultRuleDocument {
  const VaultRuleDocument(this.name, this.revision, this.rules, this.providers);
  final String name, revision;
  final List<String> rules;
  final List<String> providers;
  factory VaultRuleDocument.fromJson(String expected, Map<String, dynamic> j) {
    if (j['name'] != expected ||
        j['mode'] != 'preview_only' ||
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
    );
  }
}

class VaultRulePreview {
  const VaultRulePreview(this.matches, this.reason);
  final bool matches;
  final String reason;
  factory VaultRulePreview.fromJson(String revision, Map<String, dynamic> j) {
    if (j['mode'] != 'preview_only' ||
        j['revision'] != revision ||
        !['would_match', 'ask'].contains(j['decision'])) {
      throw const FormatException('Unexpected vault rule preview');
    }
    return VaultRulePreview(
      j['decision'] == 'would_match',
      j['reason'] as String,
    );
  }
}

class VaultRuleConflict implements Exception {
  const VaultRuleConflict();
}
