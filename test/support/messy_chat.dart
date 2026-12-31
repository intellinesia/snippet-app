// A messy lead chat, modelled on real ones: agents messaging both ways
// between runs with no message in between, a run of one step and one of
// fifty, long commands and ids, failures, a restart note, an owed reply the
// service cut, a picture that fails to load, sixteen changed files, nested
// lists and code, and a run still going at the end. Shared by the chat's
// layout test and the picture harness.

Map<String, dynamic> _ev(String kind, Map<String, dynamic> m) =>
    {'kind': kind, ...m};

List<Map<String, dynamic>> messyChat() => [
      // A messy lead chat, as the real ones run: agents messaging both
      // ways between runs with no message in between, a run of one step
      // and one of fifty, long commands and ids, failures, notes, an
      // owed reply cut by the service, nested lists and code.
      _ev('user_input', {
        'text':
            'Ship #373 to main once the reviewer and the disk lane are happy. Watch the Android build too.'
      }),
      _ev('assistant_text', {
        'text':
            'On it. I will check the review, the disk lane and the Android build, then merge.'
      }),
      _ev('tool_call', {
        'tool_name': 'read_task',
        'arguments': {'task_id': '561a550c-13e0-4cd5-a956-9b8706e2f1aa'}
      }),
      _ev('tool_result', {
        'tool_name': 'read_task',
        'result': {
          'data': {
            'title': 'Fix fail-open credential redaction on malformed headers'
          }
        }
      }),
      _ev('agent_message', {
        'agent_id': 'acra',
        'body':
            'The rust lane is green. Disk lane still holds 6.8G in /tmp from 6f44f301.'
      }),
      _ev('tool_call', {
        'tool_name': 'bash',
        'arguments': {
          'command':
              'cd /home/snippet/code/snippet-service && gh pr view 373 --json state,mergeable,statusCheckRollup --jq .state'
        }
      }),
      _ev('tool_result', {
        'tool_name': 'bash',
        'result': {
          'data': {'exit_code': 0, 'stdout': 'OPEN'}
        }
      }),
      _ev('tool_call', {
        'tool_name': 'read_chat',
        'arguments': {'task': 'task:561a550c-13e0-4cd5-a956-9b8706e2f1aa'}
      }),
      _ev('tool_result', {
        'tool_name': 'read_chat',
        'result': {
          'data': {'messages': 3}
        }
      }),
      _ev('agent_message', {
        'agent_id': 'acra',
        'outbound': true,
        'body':
            'Please clear /tmp on the disk lane and tell me when it is under 2G.'
      }),
      _ev('tool_call', {
        'tool_name': 'bash',
        'arguments': {
          'command':
              "python3 - <<'PY'\nimport json,sys\nprint(json.load(open('/tmp/lanes.json'))['disk'])\nPY"
        }
      }),
      _ev('tool_result', {
        'tool_name': 'bash',
        'result': {
          'data': {'exit_code': 0, 'stdout': '6.8G'}
        }
      }),
      _ev('agent_message', {
        'agent_id': 'reviewer',
        'body': 'Review done on #373: two nits, no blockers. Approving.'
      }),
      for (var i = 0; i < 5; i++) ...[
        _ev('tool_call', {
          'tool_name': i.isEven ? 'read_file' : 'bash',
          'arguments': i.isEven
              ? {
                  'path':
                      'android/app/src/main/kotlin/com/snippet/app/MainActivity$i.kt'
                }
              : {
                  'command':
                      'C=61da4a3c690e0b30923efeb5590d05d795b037bf; git checkout -q --detach \$C && git rev-parse HEAD && ./gradlew assembleRelease --stacktrace --no-daemon -Pflavor=prod'
                }
        }),
        _ev('tool_result', {
          'tool_name': i.isEven ? 'read_file' : 'bash',
          'result': i.isEven
              ? {
                  'data': {'content': 'a\nb'}
                }
              : {
                  'data': {
                    'exit_code': 0,
                    'stdout': '61da4a3c690e0b30923efeb5590d05d795b037bf'
                  }
                }
        }),
      ],
      _ev('agent_message',
          {'agent_id': 'acra', 'body': 'Done. /tmp is at 1.4G now.'}),
      _ev('assistant_text', {
        'text':
            'Here is where it stands:\n\n1. **Review:** approved, with two nits:\n   - rename `redact_headers` to `redact_header_values`\n   - add a test for an empty `Authorization` header\n2. **Disk lane:** cleared to 1.4G.\n3. **Android:** the release build passes.\n\n```rust\nfn redact_header_values(h: &mut HeaderMap) {\n    for v in h.values_mut() { *v = HeaderValue::from_static("[redacted]"); }\n}\n```\n\nShould I merge #373 into main?'
      }),
      _ev('user_input', {
        'text':
            '<owed_reply from="agent:acra" thread_id="dm:acra" event_id="e991" waiting_minutes="42"><note>This question or blocker is still waiting.</note><body>Can you confirm the disk lane should keep the 6f44f301 artefacts for the bisect, or can I drop them? They are 4.1G and the next build needs room on the volume, which is down to the last few gigabytes (65G of 70G used) and the review lane writes its own target dir there as well, so if we keep both the next nightly will fail with no space left on device before it reaches the Android step, which is what happened on Monday when the volume filled and the whole run had to start again from the top</body></owed_reply>'
      }),
      _ev('system_decision', {
        'step': 'turn_restarted',
        'reasoning':
            'Claude Code went silent for 10 minutes mid-turn, so it was restarted and asked to carry on.'
      }),
      _ev('tool_call', {
        'tool_name': 'bash',
        'arguments': {'command': 'df -h /home'}
      }),
      _ev('tool_result', {
        'tool_name': 'bash',
        'result': {
          'data': {'exit_code': 0, 'stdout': '/dev/vda 70G 65G 5G 93% /home'}
        }
      }),
      for (var i = 0; i < 50; i++) ...[
        _ev('tool_call', {
          'tool_name': i % 3 == 0
              ? 'read_file'
              : i % 3 == 1
                  ? 'change_files'
                  : 'bash',
          'arguments': i % 3 == 0
              ? {'path': 'src/harness/redact_$i.rs'}
              : i % 3 == 1
                  ? {
                      'path': 'src/harness/redact_$i.rs',
                      'action': 'replace',
                      'find': 'a',
                      'with': 'b\nc'
                    }
                  : {
                      'command':
                          'cargo test -p harness redact_$i -- --nocapture'
                    }
        }),
        _ev('tool_result', {
          'tool_name': i % 3 == 0
              ? 'read_file'
              : i % 3 == 1
                  ? 'change_files'
                  : 'bash',
          'result': i % 3 == 2 && i == 20
              ? {
                  'data': {
                    'exit_code': 101,
                    'stdout':
                        "thread 'redact_20' panicked at src/harness/redact_20.rs:41:5:\nassertion failed: out.contains(\"[redacted]\")"
                  }
                }
              : i % 3 == 0
                  ? {
                      'data': {'content': 'x'}
                    }
                  : i % 3 == 1
                      ? {'status': 'ok'}
                      : {
                          'data': {
                            'exit_code': 0,
                            'stdout': 'test result: ok. 1 passed'
                          }
                        }
        }),
      ],
      _ev('file_presented', {
        'path': '/home/saurav/snippet-app/shots/missing-android-build.png',
        'caption': 'Android release build'
      }),
      _ev('turn_changes', {
        'status': 'done',
        'add': 412,
        'del': 97,
        'total_files': 16,
        'files': [
          for (var i = 0; i < 16; i++)
            {
              'path': i < 12
                  ? 'src/harness/redact_$i.rs'
                  : 'android/app/src/main/kotlin/com/snippet/app/very/long/package/name/MainActivity$i.kt',
              'add': 10 + i * 3,
              'del': i
            },
        ]
      }),
      _ev('assistant_text', {
        'text':
            'The redaction fix is in, and 49 of 50 test runs passed on the first try. The one that failed now passes.'
      }),
      // Artifacts shown one after another: a picture, a web page, a
      // document and code, then a text message, then a lone one.
      _ev('artifact_presented', {
        'id': 'art-shot',
        'version': 1,
        'title': 'Transcript C, agent chat',
        'artifact_kind': 'image',
      }),
      _ev('artifact_presented', {
        'id': 'art-page',
        'version': 2,
        'title': 'Cadence setup directions',
        'artifact_kind': 'html',
      }),
      _ev('artifact_presented', {
        'id': 'art-doc',
        'version': 1,
        'title': 'Release notes for alpha.19',
        'artifact_kind': 'markdown',
      }),
      _ev('artifact_presented', {
        'id': 'art-code',
        'version': 1,
        'title': 'redact.rs',
        'artifact_kind': 'code',
      }),
      _ev('assistant_text', {'text': 'The four are above. One more:'}),
      _ev('artifact_presented', {
        'id': 'art-table',
        'version': 1,
        'title': 'Test runs by lane',
        'artifact_kind': 'csv',
      }),
      // Agents' check marks on what they read, delivered to this session as
      // reactions: notes to the agent, never lines in the chat.
      _ev('user_input', {
        'text':
            '<reaction from="agent:cadence" emoji="check" to_message="evt-41"><note>Acknowledgment only; it does not answer a question or authorize action.</note></reaction>'
      }),
      _ev('agent_message', {
        'agent_id': 'docs',
        'body': 'I added #373 to the release notes under Security.'
      }),
      _ev('user_input', {
        'text':
            '<reaction from="agent:snippet" emoji="check" to_message="evt-42"><note>Acknowledgment only; it does not answer a question or authorize action.</note></reaction>'
      }),
      _ev('agent_message', {
        'agent_id': 'acra',
        'body': 'Bisect artefacts kept on the big volume.'
      }),
      _ev('tool_call', {
        'tool_name': 'bash',
        'arguments': {
          'command':
              'flutter build apk --release --target-platform android-arm64 --split-per-abi'
        }
      }),
    ];
