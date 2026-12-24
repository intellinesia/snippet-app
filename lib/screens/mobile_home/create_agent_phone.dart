import 'package:flutter/material.dart';

import '../../error_text.dart';
import '../../agent_character.dart';
import '../../agent_directory.dart';
import '../../api.dart';
import '../../mobile_kit.dart';
import '../../plain_error.dart';
import '../../tap_detector.dart';
import '../../theme.dart';

/// Create agent (HM-11). Only what the build call sends is offered: it takes
/// no profile, wake or reach fields.
class PhoneCreateAgentPage extends StatefulWidget {
  const PhoneCreateAgentPage({super.key, required this.client});
  final DaemonClient client;

  @override
  State<PhoneCreateAgentPage> createState() => _PhoneCreateAgentPageState();
}

class _PhoneCreateAgentPageState extends State<PhoneCreateAgentPage> {
  final _name = TextEditingController(), _role = TextEditingController();
  String _character = '01';
  static const _initialAvatars = 12;
  List<String> _characters = const [];
  bool _showAllAvatars = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    CharacterRoster.load().then((r) {
      if (mounted) {
        setState(() => _characters = r.characters.keys.toList());
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _name.dispose();
    _role.dispose();
    super.dispose();
  }

  bool get _valid => _name.text.trim().isNotEmpty;

  Future<void> _create() async {
    if (!_valid || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final name = _name.text.trim(), role = _role.text.trim();
    final prompt = role.length >= 12
        ? role
        : '$name: ${role.isEmpty ? 'a general purpose agent' : role}, working as a named member of the crew.';
    try {
      final buildId = await widget.client.buildCoordinationAgent(prompt,
          nickname: name, character: _character);
      watchAgentBuild(widget.client, buildId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = thrownText(e);
        });
      }
    }
  }

  Widget _box({required Widget child}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(16)),
          child: child,
        ),
      );

  Widget _text(TextEditingController c, String hint) => _box(
        child: TextField(
          controller: c,
          onChanged: (_) => setState(() {}),
          cursorColor: AppColors.fg1,
          style: sans(15, color: AppColors.fg1),
          decoration: InputDecoration.collapsed(
              hintText: hint, hintStyle: sans(15, color: AppColors.fg3)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.bg,
      child: MkPage(
        title: 'New agent',
        onBack: () => Navigator.of(context).pop(),
        bottomClearance: false,
        slivers: [
          SliverList(
            delegate: SliverChildListDelegate([
              const MkSection('Name'),
              _text(_name, 'Name'),
              const MkSection('Role'),
              _text(_role, 'What it is for'),
              const MkSection('Appearance'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LayoutBuilder(builder: (context, c) {
                  final cell = c.maxWidth / 6;
                  return Wrap(children: [
                    for (final id in _showAllAvatars
                        ? _characters
                        : _characters.take(_initialAvatars))
                      Semantics(
                        button: true,
                        selected: id == _character,
                        label: 'Character $id',
                        excludeSemantics: true,
                        child: TapDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _character = id),
                          child: SizedBox(
                            width: cell,
                            height: 48 > cell ? 48 : cell,
                            child: Center(
                              child: Container(
                                width: id == _character ? 48 : 44,
                                height: id == _character ? 48 : 44,
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: id == _character
                                        ? Border.all(
                                            color: AppColors.fg2, width: 2)
                                        : null),
                                child: ClipOval(
                                    child: AgentCharacter(id,
                                        size: 40, staggerKey: id)),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ]);
                }),
              ),
              if (!_showAllAvatars && _characters.length > _initialAvatars)
                MkGroup(children: [
                  MkGroupRow(
                    icon: 'ellipsis',
                    label: 'Show all avatars',
                    onTap: () => setState(() => _showAllAvatars = true),
                  ),
                ]),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 16, 28, 0),
                  child: ErrorText(_error!, style: sans(13, color: AppColors.fg2)),
                ),
              if (!_valid)
                Padding(
                    padding: const EdgeInsets.fromLTRB(28, 16, 28, 0),
                    child: Text('Add a name',
                        style: sans(13, color: AppColors.fg3))),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: MkPill('Create', busy: _busy,
                    key: const ValueKey('create-button'),
                    expand: true,
                    tone: MkPillTone.primary,
                    onTap: _valid ? _create : null),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}
