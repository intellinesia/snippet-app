# Manual visual captures

These widget scenes render screenshots for human inspection. They are not goldens
and do not compare those images in CI. They run only when called explicitly:

```sh
mkdir -p /tmp/snippet-shots
flutter test --dart-define=SHOT_DIR=/tmp/snippet-shots tool/visual_captures
flutter test --dart-define=SHOT_DIR=/tmp/snippet-shots test/wakes_visual_capture_test.dart
```

The normal `flutter test` run still checks the corresponding behavior:

| Capture | Automated checks |
| --- | --- |
| Phone empty state and task actions | `agents_home_spec_test.dart`, `tasks_phone_detail_test.dart` test actual empty-state copy/placement, task action visibility, fill, completion and refusal. |
| Emoji chips, picker and font preview | `reaction_emoji_test.dart`, `agent_message_reply_react_test.dart` assert platform font fallbacks, chip geometry and a working react/reply path. |
| v19 phone visual composition | `chat_composer_header_spec_test.dart`, `chat_cards_spec_test.dart`, `chat_qa_fixtures_test.dart` cover phone geometry, text scales, approval layout and the actual phone option-answer flow. |
| Canvas desktop screenshot walkthrough | Its capture test returned immediately in CI without `SHOT_DIR`; `canvas_layout_test.dart` and `canvas_redesign_states_test.dart` continue to assert canvas behavior. |
| Wakes grouped screenshots | `wakes_test.dart` exercises actual schedules and empty state; the right-click menu with Edit and Pause remains in the default suite. |

## Separate accessibility finding

On Android layout at 360 logical pixels and system text scale 2.0, a Canvas
choose-one ask with options "Compact" and "Roomy" overflows vertically by 4px in
the fixed-height mobile option row (the label column in
`lib/chat/ask_kit.dart`). To reproduce, set the Canvas option test's text scale
in `test/chat_qa_fixtures_test.dart` to 2.0 and run it by name; Flutter reports
the overflow on both options. The default interaction test uses the original
capture scale, 1.0. The pruning does not change the option layout.
