/// Quiet v4 outline glyphs: 30 SVGs, stroke 2.0 on a 22-unit optical em,
/// round caps and joins, painted with `currentColor`. Bundled under
/// `assets/icons/quiet/`; [AppIcon] resolves these names and the legacy
/// Solar aliases below to them.
///
/// There are no filled variants by design: selected and active states are
/// carried by inverted plates and tonal fills, never by glyph fill, so
/// [AppIcon.filled] is ignored for Quiet glyphs.
library;

/// Asset directory holding the 30 Quiet v4 SVGs.
const String quietIconDir = 'assets/icons/quiet/';

/// The 30 Quiet v4 glyph names, also usable directly as [AppIcon] names.
const Set<String> quietGlyphNames = {
  'accounts',
  'agents',
  'artifacts',
  'back',
  'check',
  'circle',
  'filecode',
  'filetext',
  'filter',
  'group',
  'hand',
  'machine',
  'memory',
  'mic',
  'palette',
  'play',
  'plus',
  'profiles',
  'right',
  'routing',
  'search',
  'send',
  'sessions',
  'tasks',
  'usage',
  'vault',
  'wakes',
  'warn',
  'web',
  'working',
};

/// Legacy Solar [AppIcon] names that resolve to a Quiet glyph by metaphor.
/// Names not listed keep their Solar glyph (chevrons, x, folder variants,
/// compounds like check-circle, and every metaphor the set does not cover).
const Map<String, String> quietIconAliases = {
  // Agents and people.
  'agent': 'agents',
  'agents': 'agents',
  'bot': 'agents',
  'user': 'profiles',
  'users': 'group',
  // Sessions and messages.
  'sessions': 'sessions',
  'chat': 'sessions',
  'chat-thread': 'sessions',
  'message': 'sessions',
  'message-text': 'sessions',
  // Tasks and checklists.
  'task': 'tasks',
  'list-checks': 'tasks',
  'clipboard': 'tasks',
  // Files and artifacts.
  'artifacts': 'artifacts',
  'file': 'filetext',
  'file-text': 'filetext',
  'file-code': 'filecode',
  // Generic marks.
  'check': 'check',
  'circle': 'circle',
  'play': 'play',
  'plus': 'plus',
  'add': 'plus',
  'search': 'search',
  'send': 'send',
  'send-right': 'send',
  'arrow-up': 'send',
  'mic': 'mic',
  'back': 'back',
  'right': 'right',
  'chevron-right': 'right',
  'arrow-left': 'back',
  'filter': 'filter',
  'sliders': 'filter',
  'sliders-horizontal': 'filter',
  'warn': 'warn',
  'alert-triangle': 'warn',
  'hand': 'hand',
  // Status and system metaphors.
  'working': 'working',
  'activity': 'working',
  'usage': 'usage',
  'gauge': 'usage',
  'analytics': 'usage',
  'vault': 'vault',
  'lock': 'vault',
  'wakes': 'wakes',
  'clock': 'wakes',
  'scheduled': 'wakes',
  'timer': 'wakes',
  'memory': 'memory',
  'brain': 'memory',
  'machine': 'machine',
  'monitor': 'machine',
  'laptop': 'machine',
  'routing': 'routing',
  'git-branch': 'routing',
  'route': 'routing',
  'git-fork': 'routing',
  'web': 'web',
  'globe': 'web',
};

/// Phone-only Quiet glyphs for chrome that still drew Solar's thinner
/// strokes beside the Quiet set (the gear beside search, hollow menu dots).
/// Desktop keeps its Solar glyphs.
const Map<String, String> quietPhoneAliases = {
  'settings': 'settings',
  'gear': 'settings',
  'more-vertical': 'morev',
  'more-horizontal': 'more',
  'x': 'close',
  'close': 'close',
  'chevron-down': 'down',
  'chevron-up': 'up',
  'chevron-left': 'left',
  'edit': 'edit',
  'pencil': 'edit',
  'bell': 'bell',
  'trash': 'trash',
  'copy': 'copy',
  'link': 'link',
  'external-link': 'external',
  'image': 'image',
};

/// The Quiet glyph [name] resolves to, or null when it stays on Solar.
String? quietIconFor(String name) {
  if (quietGlyphNames.contains(name)) return name;
  return quietIconAliases[name];
}

/// Bundled SVG asset for a Quiet glyph name.
String quietIconAsset(String glyph) => '$quietIconDir$glyph.svg';
