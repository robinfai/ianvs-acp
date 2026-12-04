import 'package:ianvs_acp_runtime/acp_chat_session.dart';
import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:ianvs_acp_runtime/ianvs_acp_runtime.dart';

void main() {
  test(
    'adapter restores turn boundaries and merges partial tool omissions',
    () async {
      final native = _FakeNativeApi();
      final runtime = IanvsRustRuntime(
        native: native,
        pollInterval: const Duration(milliseconds: 1),
      );
      final session = AcpRuntimeChatSession(
        runtime: runtime,
        sessionId: 's',
        agentName: 'test',
        cwd: '/tmp',
      );
      addTearDown(runtime.dispose);
      addTearDown(session.dispose);
      var sequence = 0;
      void event(String type, Map<String, Object?> payload) =>
          native.events.add(
            jsonEncode({
              'schemaVersion': 5,
              'sequence': ++sequence,
              'type': type,
              ...payload,
            }),
          );
      final restored = session.restore();
      event('render_snapshot_chunk', {
        'requestId': native.lastRestoreId,
        'sessionId': 's',
        'chunkIndex': 0,
        'isLast': true,
        'updates': [
          for (final n in [1, 2]) ...[
            {'sessionId': 's', 'kind': 'user_message', 'text': 'user $n'},
            {'sessionId': 's', 'kind': 'assistant_text', 'text': 'answer $n'},
            {'sessionId': 's', 'kind': 'turn_completed'},
          ],
        ],
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(session.state.messages, isEmpty);
      event('session_update', {
        'update': {
          'sessionId': 's',
          'kind': 'session_restored',
          'requestId': native.lastRestoreId,
        },
      });
      await restored.timeout(const Duration(seconds: 2));
      expect(session.state.messages.map((m) => m.turnId), [1, 1, 2, 2]);
      final sent = session.send('third');
      event('render_update', {
        'update': {
          'sessionId': 's',
          'kind': 'tool_call',
          'text': 'Run',
          'metadata': {
            'toolCallId': 'tool',
            'status': 'pending',
            'rawInput': {'server': 'bridge', 'tool': 'read'},
          },
        },
      });
      event('render_update', {
        'update': {
          'sessionId': 's',
          'kind': 'tool_call',
          'text': ' ',
          'metadata': {
            'toolCallId': 'tool',
            'status': 'completed',
            'rawInput': null,
          },
        },
      });
      event('render_update', {
        'update': {
          'sessionId': 's',
          'kind': 'turn_completed',
          'metadata': {
            'requestId': native.lastPrompt!['requestId'],
            'stopReason': 'end_turn',
          },
        },
      });
      await sent.timeout(const Duration(seconds: 2));
      final tool = session.state.messages.last;
      expect(tool.turnId, 3);
      expect(tool.text, 'Run');
      expect(tool.metadata['rawInput'], {'server': 'bridge', 'tool': 'read'});
      expect(tool.metadata['status'], 'completed');
    },
  );

  test(
    'runtime stream closure fails pending operations without normal completion',
    () async {
      final runtime = IanvsRustRuntime(native: _FakeNativeApi());
      final session = AcpRuntimeChatSession(
        runtime: runtime,
        sessionId: 's',
        agentName: 'test',
      );
      addTearDown(session.dispose);
      final pending = expectLater(session.send('pending'), throwsStateError);
      await runtime.dispose();
      await pending;
      expect(session.state.error, contains('stream closed'));
      expect(session.lastResultMeta, isNull);
    },
  );

  test('session adapter waits for matching prompt result on cancel', () async {
    final native = _FakeNativeApi();
    final runtime = IanvsRustRuntime(
      native: native,
      pollInterval: const Duration(milliseconds: 1),
    );
    final session = AcpRuntimeChatSession(
      runtime: runtime,
      sessionId: 's',
      agentName: 'test',
    );
    addTearDown(runtime.dispose);
    addTearDown(session.dispose);
    final send = session.send('hello');
    var stopped = false;
    final stop = session.stop().then((_) => stopped = true);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(stopped, isFalse);
    expect(session.state.isSending, isTrue);
    native.events.add(
      jsonEncode({
        'schemaVersion': 5,
        'sequence': 1,
        'type': 'render_update',
        'update': {
          'sessionId': 's',
          'kind': 'turn_completed',
          'metadata': {
            'requestId': native.lastPrompt!['requestId'],
            'stopReason': 'cancelled',
            'resultMeta': {
              'quota': {'remaining': 42},
            },
          },
        },
      }),
    );
    await send.timeout(const Duration(seconds: 2));
    await stop;
    expect(stopped, isTrue);
    expect(session.state.isSending, isFalse);
    expect(session.lastResultMeta, {
      'quota': {'remaining': 42},
    });
    session.dispose();
    expect(native.disposed, isFalse);
  });

  test(
    'explicit replace environment and no restart survive the native boundary',
    () async {
      final native = _FakeNativeApi();
      final runtime = IanvsRustRuntime(native: native);
      addTearDown(runtime.dispose);
      runtime.startAgent(
        environmentPolicy: AcpEnvironmentPolicy.replace,
        agentName: 'fixture',
        command: 'fixture',
        environment: {'CODEX_HOME': '/isolated'},
      );
      expect(native.startedConfig!['environmentPolicy'], 'replace');
      expect(native.startedConfig!['maxRestartAttempts'], 0);
      expect(native.startedConfig!['environment'], {'CODEX_HOME': '/isolated'});
    },
  );

  test('rejects libraries that would ignore the outside-read policy', () {
    final native = _FakeNativeApi(ffiVersion: 10);
    expect(() => IanvsRustRuntime(native: native), throwsStateError);
    expect(native.startedConfig, isNull);
  });

  test('client providers and outside reads stay disabled by default', () async {
    final native = _FakeNativeApi();
    final runtime = IanvsRustRuntime(native: native);
    addTearDown(runtime.dispose);
    runtime.startAgent(
      environmentPolicy: AcpEnvironmentPolicy.inheritAndOverride,
      agentName: 'fixture',
      command: 'fixture',
    );
    expect(native.startedConfig?['enableFilesystemReadTextFile'], isFalse);
    expect(native.startedConfig?['enableFilesystemWriteTextFile'], isFalse);
    expect(native.startedConfig?['enableTerminalProvider'], isFalse);
    expect(
      native.startedConfig?['allowFilesystemReadOutsideWorkspace'],
      isFalse,
    );
  });

  test('uses adaptive default FFI drain budgets', () async {
    final runtime = IanvsRustRuntime(
      native: _FakeNativeApi(),
      pollInterval: const Duration(hours: 1),
    );
    addTearDown(runtime.dispose);

    expect(runtime.maxEventsPerPoll, 32);
    expect(runtime.maxBytesPerPoll, 2 * 1024 * 1024);
    expect(runtime.backlogDrainDelay, Duration.zero);
    expect(runtime.eventDispatchTimeSlice, const Duration(milliseconds: 4));
  });

  test('rejects FFI batch limits outside the native ABI bounds', () {
    expect(
      () => IanvsRustRuntime(
        native: _FakeNativeApi(),
        maxEventsPerPoll: IanvsRustRuntime.maxNativeEventsPerPoll + 1,
      ),
      throwsArgumentError,
    );
    expect(
      () => IanvsRustRuntime(
        native: _FakeNativeApi(),
        maxBytesPerPoll: IanvsRustRuntime.maxNativeBytesPerPoll + 1,
      ),
      throwsArgumentError,
    );
    expect(
      () => IanvsRustRuntime(
        native: _FakeNativeApi(),
        eventDispatchTimeSlice: Duration.zero,
      ),
      throwsArgumentError,
    );
  });

  test('projects versioned Rust events in strict sequence', () async {
    final native = _FakeNativeApi()
      ..events.addAll(<String>[
        jsonEncode(<String, Object?>{
          'schemaVersion': 5,
          'sequence': 1,
          'type': 'status_changed',
          'status': 'ready',
        }),
        jsonEncode(<String, Object?>{
          'schemaVersion': 5,
          'sequence': 2,
          'type': 'render_update',
          'update': <String, Object?>{
            'sessionId': 'session-1',
            'kind': 'assistant_text',
            'text': 'hello',
          },
        }),
      ]);
    final runtime = IanvsRustRuntime(
      native: native,
      pollInterval: const Duration(milliseconds: 1),
    );
    addTearDown(runtime.dispose);
    final events = await runtime.events.take(2).toList();
    expect(events.map((event) => event.sequence), <int>[1, 2]);
    expect(events.first.type, IanvsRuntimeEventType.statusChanged);
    expect(events.last.update?['text'], 'hello');
  });

  test('decodes an oversized FFI event off the event loop', () async {
    var eventLoopAdvanced = false;
    final native = _FakeNativeApi()
      ..onPoll = () {
        Timer.run(() => eventLoopAdvanced = true);
      }
      ..events.add(
        jsonEncode(<String, Object?>{
          'schemaVersion': 5,
          'sequence': 1,
          'type': 'status_changed',
          'status': 'ready',
          'padding': 'x' * (300 * 1024),
        }),
      );
    final runtime = IanvsRustRuntime(
      native: native,
      pollInterval: const Duration(milliseconds: 1),
    );
    addTearDown(runtime.dispose);

    await runtime.events.first;

    expect(eventLoopAdvanced, isTrue);
  });

  test('drains a native backlog in cooperative slices', () async {
    final native = _FakeNativeApi();
    for (var sequence = 1; sequence <= 9; sequence += 1) {
      native.events.add(
        jsonEncode(<String, Object?>{
          'schemaVersion': 5,
          'sequence': sequence,
          'type': 'status_changed',
          'status': 'ready',
        }),
      );
    }
    final runtime = IanvsRustRuntime(
      native: native,
      pollInterval: const Duration(milliseconds: 100),
      maxEventsPerPoll: 2,
      backlogDrainDelay: const Duration(milliseconds: 4),
    );
    addTearDown(runtime.dispose);

    final stopwatch = Stopwatch()..start();
    final events = await runtime.events.take(9).toList();
    stopwatch.stop();

    expect(
      events.map((event) => event.sequence),
      orderedEquals(<int>[1, 2, 3, 4, 5, 6, 7, 8, 9]),
    );
    expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 350)));
  });

  test('yields while projecting one large decoded event batch', () async {
    var eventLoopAdvanced = false;
    var eventLoopAdvancedBeforeLastEvent = false;
    final native = _FakeNativeApi()
      ..onPoll = () {
        Timer.run(() => eventLoopAdvanced = true);
      };
    for (var sequence = 1; sequence <= 4; sequence += 1) {
      native.events.add(
        jsonEncode(<String, Object?>{
          'schemaVersion': 5,
          'sequence': sequence,
          'type': 'status_changed',
          'status': 'ready',
        }),
      );
    }
    final runtime = IanvsRustRuntime(
      native: native,
      pollInterval: const Duration(milliseconds: 1),
      eventDispatchTimeSlice: const Duration(milliseconds: 1),
    );
    addTearDown(runtime.dispose);

    final events = await runtime.events.take(4).map((event) {
      final projectionWork = Stopwatch()..start();
      while (projectionWork.elapsed < const Duration(milliseconds: 2)) {}
      if (event.sequence == 4) {
        eventLoopAdvancedBeforeLastEvent = eventLoopAdvanced;
      }
      return event;
    }).toList();

    expect(events.map((event) => event.sequence), <int>[1, 2, 3, 4]);
    expect(eventLoopAdvancedBeforeLastEvent, isTrue);
  });

  test('sends stable product commands instead of ACP JSON-RPC', () async {
    final native = _FakeNativeApi();
    final runtime = IanvsRustRuntime(
      native: native,
      pollInterval: const Duration(hours: 1),
    );
    runtime.startAgent(
      environmentPolicy: AcpEnvironmentPolicy.inheritAndOverride,
      agentName: 'Codex',
      persistenceIdentity: 'stable-codex',
      persistenceAliases: const <String>['Codex', 'Original Codex'],
      command: 'codex-acp',
      args: const <String>['--flag'],
      environment: const <String, String>{'TOKEN': 'secret'},
      processCwd: '/tmp',
      sessionStorePath: '/tmp/acp-sessions.sqlite3',
      sessionStoreMaxBytes: 512 * 1024 * 1024,
      sessionStoreRetentionDays: 45,
      mcpServers: const <Map<String, Object?>>[
        <String, Object?>{
          'type': 'stdio',
          'name': 'local-mcp',
          'command': 'mcp-command',
          'args': <String>[],
          'environment': <String, String>{},
        },
      ],
      permissionTimeout: const Duration(seconds: 45),
      enableFilesystemReadTextFile: true,
      enableFilesystemWriteTextFile: true,
      allowFilesystemReadOutsideWorkspace: true,
      enableTerminalProvider: true,
      maxTerminalHandles: 8,
      maxTerminalHandlesPerSession: 2,
      terminalDefaultOutputByteLimit: 1024,
      terminalMaxOutputByteLimit: 4096,
    );
    runtime.createSession(
      requestId: 'request-1',
      cwd: '/tmp',
      additionalDirectories: const <String>['/private/tmp'],
    );
    runtime.prompt(
      requestId: 'request-2',
      sessionId: 'session-1',
      text: 'hello',
    );
    expect(native.startedConfig?['command'], 'codex-acp');
    expect(native.startedConfig?['persistenceIdentity'], 'stable-codex');
    expect(native.startedConfig?['persistenceAliases'], <String>[
      'Codex',
      'Original Codex',
    ]);
    expect(native.startedConfig?['permissionTimeoutMs'], 45000);
    expect(
      native.startedConfig?['sessionStorePath'],
      '/tmp/acp-sessions.sqlite3',
    );
    expect(native.startedConfig?['sessionStoreMaxBytes'], 512 * 1024 * 1024);
    expect(native.startedConfig?['sessionStoreRetentionDays'], 45);
    expect((native.startedConfig?['mcpServers'] as List).length, 1);
    expect(native.startedConfig?['enableFilesystemReadTextFile'], isTrue);
    expect(native.startedConfig?['enableFilesystemWriteTextFile'], isTrue);
    expect(
      native.startedConfig?['allowFilesystemReadOutsideWorkspace'],
      isTrue,
    );
    expect(native.startedConfig?['enableTerminalProvider'], isTrue);
    expect(native.startedConfig?['maxTerminalHandles'], 8);
    expect(native.startedConfig?['maxTerminalHandlesPerSession'], 2);
    expect(native.startedConfig?['terminalDefaultOutputByteLimit'], 1024);
    expect(native.startedConfig?['terminalMaxOutputByteLimit'], 4096);
    expect(native.startedConfig, isNot(contains('jsonrpc')));
    expect(native.startedConfig, isNot(contains('method')));
    expect(native.lastPrompt, <String, String>{
      'requestId': 'request-2',
      'sessionId': 'session-1',
      'text': 'hello',
    });
    await runtime.dispose();
    expect(native.disposed, isTrue);
    expect(native.freed, isTrue);
  });

  test('rejects unsupported event schema at projection boundary', () {
    expect(
      () => IanvsRuntimeEvent.fromJson(<String, Object?>{
        'schemaVersion': 1,
        'sequence': 1,
        'type': 'status_changed',
      }),
      throwsFormatException,
    );
  });

  test('decodes the complete Rust terminal lifecycle event schema', () {
    final types = <String, IanvsRuntimeEventType>{
      'terminal_attached': IanvsRuntimeEventType.terminalAttached,
      'terminal_output': IanvsRuntimeEventType.terminalOutput,
      'terminal_exited': IanvsRuntimeEventType.terminalExited,
      'terminal_released': IanvsRuntimeEventType.terminalReleased,
    };
    var sequence = 1;
    for (final entry in types.entries) {
      final event = IanvsRuntimeEvent.fromJson(<String, Object?>{
        'schemaVersion': 5,
        'sequence': sequence++,
        'type': entry.key,
        'sessionId': 'session-1',
        'terminalId': 'terminal-1',
      });
      expect(event.type, entry.value);
    }
  });

  test('honors an explicitly configured native library path', () {
    expect(
      FfiIanvsAcpNativeApi.resolveLibraryPath(
        environment: const <String, String>{
          'IANVS_ACP_RUST_LIBRARY': '/custom/libianvs.dylib',
        },
        resolvedExecutable: '/Applications/ianvs.app/Contents/MacOS/ianvs',
        currentDirectory: '/workspace',
      ),
      '/custom/libianvs.dylib',
    );
  });
}

final class _FakeNativeApi implements IanvsAcpNativeApi {
  _FakeNativeApi({this.ffiVersion = IanvsRustRuntime.expectedFfiVersion});
  final Object handle = Object();
  final List<String> events = <String>[];
  Map<String, Object?>? startedConfig;
  Map<String, String>? lastPrompt;
  String? lastRestoreId;
  bool disposed = false;
  bool freed = false;
  void Function()? onPoll;

  @override
  final int ffiVersion;

  @override
  Object createRuntime() => handle;

  @override
  bool startAgent(Object runtime, Map<String, Object?> config) {
    expect(runtime, same(handle));
    startedConfig = config;
    return true;
  }

  @override
  bool createSession(
    Object runtime, {
    required String requestId,
    required String cwd,
    required List<String> additionalDirectories,
  }) => true;

  @override
  bool forkSession(
    Object runtime, {
    required String requestId,
    required String sessionId,
    required String cwd,
    required List<String> additionalDirectories,
  }) => throw UnimplementedError();

  @override
  bool restoreSession(
    Object runtime, {
    required String requestId,
    required String sessionId,
    required String cwd,
    required List<String> additionalDirectories,
    bool replayHistory = true,
  }) {
    lastRestoreId = requestId;
    return true;
  }

  @override
  bool listSessions(Object runtime, {required String requestId}) => true;

  @override
  bool closeSession(
    Object runtime, {
    required String requestId,
    required String sessionId,
  }) => true;

  @override
  bool deleteSession(
    Object runtime, {
    required String requestId,
    required String sessionId,
  }) => true;

  @override
  bool authenticate(
    Object runtime, {
    required String requestId,
    required String methodId,
  }) => true;

  @override
  bool logout(Object runtime, {required String requestId}) => true;

  @override
  bool prompt(
    Object runtime, {
    required String requestId,
    required String sessionId,
    required String text,
    List<Map<String, Object?>> attachments = const <Map<String, Object?>>[],
  }) {
    lastPrompt = <String, String>{
      'requestId': requestId,
      'sessionId': sessionId,
      'text': text,
    };
    return true;
  }

  @override
  bool cancel(
    Object runtime, {
    required String requestId,
    required String sessionId,
  }) => true;

  @override
  bool respondPermission(
    Object runtime, {
    required String requestId,
    required Map<String, Object?> decision,
  }) => true;

  @override
  bool setMode(
    Object runtime, {
    required String requestId,
    required String sessionId,
    required String modeId,
  }) => true;

  @override
  bool setConfigOption(
    Object runtime, {
    required String requestId,
    required String sessionId,
    required String configId,
    required Map<String, Object?> value,
  }) => true;

  @override
  String? pollEvents(
    Object runtime, {
    required int maxEvents,
    required int maxBytes,
    int timeoutMs = 0,
  }) {
    if (events.isEmpty) return null;
    final pollCallback = onPoll;
    onPoll = null;
    pollCallback?.call();
    final batch = <Object?>[];
    var bytes = 2;
    while (batch.length < maxEvents && events.isNotEmpty) {
      final next = events.first;
      if (batch.isNotEmpty && bytes + 1 + next.length > maxBytes) break;
      events.removeAt(0);
      batch.add(jsonDecode(next));
      bytes += (batch.length == 1 ? 0 : 1) + next.length;
    }
    return jsonEncode(<String, Object?>{
      'events': batch,
      'hasMore': events.isNotEmpty,
    });
  }

  @override
  String? lastError(Object runtime) => null;

  @override
  bool dispose(Object runtime) {
    disposed = true;
    return true;
  }

  @override
  void freeRuntime(Object runtime) {
    freed = true;
  }
}
