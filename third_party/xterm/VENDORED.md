# xterm, carried with one change

- Upstream: https://github.com/TerminalStudio/xterm.dart, pub.dev `xterm` 4.0.0.
- pub.dev archive sha256: `168dfedca77cba33fdb6f52e2cd001e9fde216e398e89335c19b524bb22da3a2`.
- Kept: `lib/`, `pubspec.yaml`, `LICENSE`, `CHANGELOG.md`. Examples, media and tests are left out.
- License: MIT, in `LICENSE`.

## The change

`lib/src/ui/custom_text_edit.dart`. Upstream sends the whole text of the hidden
input field and then asks the platform to clear it. A key typed before the clear
lands arrives with the earlier text still there, so fast typing repeats letters
(`l`, `s` reaches the shell as `lls`). Without delete detection (desktop) the
field is now left to grow and only the newly added text is sent. It is cleared
after 1000 characters. Phones use delete detection and keep the upstream path.

## Removing this copy

Go back to the pub.dev package once a release sends only new text:
`test/terminal_input_test.dart` must pass against it.

The fix is proposed upstream in
https://github.com/TerminalStudio/xterm.dart/pull/250. The related
https://github.com/TerminalStudio/xterm.dart/pull/226 changes the same method.
