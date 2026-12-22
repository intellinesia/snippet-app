import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;
import 'desk_rail.dart' show deskFocusRing;
import 'reader/reader_header.dart' show ReaderIconButton;

/// The list's search look, typed into in place: it narrows the rows below.
class DeskSearchField extends StatefulWidget {
  const DeskSearchField({
    super.key,
    this.fieldKey,
    required this.hint,
    required this.text,
    required this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.onClose,
  });
  final Key? fieldKey;
  final String hint;
  final String text;
  final ValueChanged<String> onChanged;
  final VoidCallback? onSubmitted;
  final FocusNode? focusNode;

  /// For a field that opens and closes: the button at its end closes it.
  final VoidCallback? onClose;

  @override
  State<DeskSearchField> createState() => _DeskSearchFieldState();
}

class _DeskSearchFieldState extends State<DeskSearchField> {
  late final _text = TextEditingController(text: widget.text);
  FocusNode? _own;
  FocusNode get _focus => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void didUpdateWidget(DeskSearchField old) {
    super.didUpdateWidget(old);
    if (widget.text != _text.text) _text.text = widget.text;
  }

  @override
  void dispose() {
    _text.dispose();
    _own?.dispose();
    super.dispose();
  }

  void _clear() {
    _text.clear();
    widget.onChanged('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final close = widget.onClose;
    final style = sans(14, color: Desk.listText);
    final field = TextField(
      key: widget.fieldKey,
      controller: _text,
      focusNode: _focus,
      onChanged: widget.onChanged,
      onSubmitted:
          widget.onSubmitted == null ? null : (_) => widget.onSubmitted!(),
      style: style,
      cursorWidth: 1.5,
      cursorColor: Desk.listText,
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        hintText: widget.hint,
        hintMaxLines: 1,
        hintStyle: style.copyWith(color: Desk.railText),
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([_focus, movingByKeyboard]),
      builder: (context, field) => Container(
        constraints: BoxConstraints(minHeight: scaledChrome(context, 36)),
        padding: const EdgeInsets.only(left: 11, right: 4),
        decoration: BoxDecoration(
            color: Desk.searchFill, borderRadius: BorderRadius.circular(10)),
        // Never null: that would rebuild the field and drop what is typed.
        foregroundDecoration:
            deskFocusRing(_focus.hasFocus && movingByKeyboard.value, 10) ?? const BoxDecoration(),
        child: Row(children: [
          AppIcon('search', size: 16, color: Desk.railText),
          const SizedBox(width: 9),
          Expanded(child: field!),
          if (close != null || widget.text.isNotEmpty)
            ReaderIconButton('x',
                size: 28,
                iconSize: 14,
                tooltip: close != null ? 'Close search' : 'Clear',
                onTap: close ?? _clear)
          else
            const SizedBox(width: 7),
        ]),
      ),
      // With nothing typed, Escape is left to the screen around the list.
      child: CallbackShortcuts(bindings: {
        if (widget.text.isNotEmpty)
          const SingleActivator(LogicalKeyboardKey.escape): close ?? _clear,
      }, child: field),
    );
  }
}
