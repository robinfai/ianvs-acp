import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:ianvs_acp_runtime/ianvs_acp_runtime.dart';

import '../platform/agent_process_environment.dart';
import 'acp_agent_capabilities.dart';
import 'acp_agent_client.dart';
import 'acp_available_commands.dart';
import 'package:ianvs_agent_core/models/chat_permission_request.dart';
import 'acp_session_catalog.dart';
import 'package:ianvs_agent_core/models/chat_session_settings.dart';
import 'agent_event.dart';
import 'agent_session.dart';
import 'package:ianvs_agent_core/models/prompt_attachment.dart';
import 'session_title.dart';

typedef AcpMcpServersProvider = Future<List<Map<String, Object?>>> Function();

/// ACP client projection backed by the Rust runtime.
///
/// This exposes only operations already owned by `ianvs-acp-core`. Unsupported
/// capability projections remain hidden; methods never open a parallel
/// protocol connection because that would split authoritative session state.
final class RustAcpAgentClient implements AcpAgentClient {
  RustAcpAgentClient({
    required this.agentName,
    required this.agentCommand,
    this.agentPersistenceId,
    this.agentPersistenceAliases = const <String>[],
    this.agentArgs = const <String>[],
    this.agentCwd,
    this.sessionStorePath,
    this.sessionStoreMaxBytes,
    this.sessionStoreRetentionDays,
    this.mcpServers = const <Map<String, Object?>>[],
    this.mcpServersProvider,
    this.envOverrides = const <String, String>{},
    this.inheritedProcessEnvironment,
    this.additionalDirectories = const <String>[],
    IanvsRustRuntime? runtime,
    this.connectTimeout = const Duration(seconds: 30),
    this.permissionTimeout = const Duration(minutes: 2),
    this.enableFilesystemReadTextFile = false,
    this.enableFilesystemWriteTextFile = false,
    this.allowFilesystemReadOutsideWorkspace = false,
    this.enableTerminalProvider = false,
    this.maxTerminalHandles,
    this.maxTerminalHandlesPerSession,
    this.terminalDefaultOutputByteLimit,
    this.terminalMaxOutputByteLimit,
  }) : _runtime = runtime {
    if (connectTimeout.inMilliseconds < 1) {
      throw ArgumentError.value(
        connectTimeout,
        'connectTimeout',
        'must be positive',
      );
    }
    if (permissionTimeout.inMilliseconds < 1) {
      throw ArgumentError.value(
        permissionTimeout,
        'permissionTimeout',
        'must be positive',
      );
    }
    if (runtime != null) _subscribeToRuntime(runtime);
  }

  final String agentName;
  final String agentCommand;
  final String? agentPersistenceId;
  final List<String> agentPersistenceAliases;
  final List<String> agentArgs;
  final String? agentCwd;
  final String? sessionStorePath;
  final int? sessionStoreMaxBytes;
  final int? sessionStoreRetentionDays;
  final List<Map<String, Object?>> mcpServers;
  final AcpMcpServersProvider? mcpServersProvider;
  final Map<String, String> envOverrides;
  final Map<String, String>? inheritedProcessEnvironment;
  final List<String> additionalDirectories;
  final Duration connectTimeout;
  final Duration permissionTimeout;
  final bool enableFilesystemReadTextFile;
  final bool enableFilesystemWriteTextFile;
  final bool allowFilesystemReadOutsideWorkspace;
  final bool enableTerminalProvider;
  final int? maxTerminalHandles;
  final int? maxTerminalHandlesPerSession;
  final int? terminalDefaultOutputByteLimit;
  final int? terminalMaxOutputByteLimit;
  IanvsRustRuntime? _runtime;

  final StreamController<ChatPermissionRequest> _permissionRequests =
      StreamController<ChatPermissionRequest>.broadcast(sync: true);
  final StreamController<ChatPermissionInvalidation> _permissionInvalidations =
      StreamController<ChatPermissionInvalidation>.broadcast(sync: true);
  final StreamController<AcpAvailableCommandsUpdate> _availableCommandsUpdates =
      StreamController<AcpAvailableCommandsUpdate>.broadcast(sync: true);
  final Map<String, Completer<AgentSession>> _pendingCreates =
      <String, Completer<AgentSession>>{};
  final Map<String, ({String cwd, List<String> additionalDirectories})>
  _createContexts =
      <String, ({String cwd, List<String> additionalDirectories})>{};
  final Map<String, Completer<AcpSessionRestoreSummary>> _pendingRestores =
      <String, Completer<AcpSessionRestoreSummary>>{};
  final Map<
    String,
    ({String sessionId, String cwd, List<String> additionalDirectories})
  >
  _restoreContexts =
      <
        String,
        ({String sessionId, String cwd, List<String> additionalDirectories})
      >{};
  final Map<String, String> _restoreRequestBySession = <String, String>{};
  final Map<String, int> _restoreNextSnapshotChunk = <String, int>{};
  final Map<String, AcpSessionRestoreEventObserver> _restoreStreamObservers =
      <String, AcpSessionRestoreEventObserver>{};
  final Map<String, int> _restoreStreamEventCounts = <String, int>{};
  final Map<String, Completer<List<AcpProjectSessions>>> _pendingCatalogs =
      <String, Completer<List<AcpProjectSessions>>>{};
  final Map<String, Completer<void>> _pendingSessionLifecycle =
      <String, Completer<void>>{};
  final Map<String, Completer<void>> _pendingAuthentication =
      <String, Completer<void>>{};
  final Map<String, Completer<bool>> _pendingModes =
      <String, Completer<bool>>{};
  final Map<String, Completer<List<ChatConfigOption>>> _pendingConfigs =
      <String, Completer<List<ChatConfigOption>>>{};
  final Map<String, String> _configRequestBySession = <String, String>{};
  final Map<String, StreamController<AgentEvent>> _promptStreams =
      <String, StreamController<AgentEvent>>{};
  final Map<String, String> _promptRequestIds = <String, String>{};
  final Map<String, ChatPermissionRequest> _pendingPermissions =
      <String, ChatPermissionRequest>{};
  final Map<String, AgentSession> _sessions = <String, AgentSession>{};
  final Map<String, ChatSessionSettings> _settings =
      <String, ChatSessionSettings>{};
  final LinkedHashMap<String, AcpAvailableCommandsUpdate>
  _availableCommandsBySession =
      LinkedHashMap<String, AcpAvailableCommandsUpdate>();
  final Map<String, int> _availableCommandsBytesBySession = <String, int>{};
  int _availableCommandsCacheBytes = 0;
  StreamSubscription<IanvsRuntimeEvent>? _eventSubscription;
  Completer<void>? _connecting;
  AcpAgentCapabilities? _capabilities;
  int _nextRequestId = 1;
  bool _connected = false;
  String? _handledRuntimeFailure;
  bool _disposed = false;

  IanvsRustRuntime get _runtimeInstance {
    final existing = _runtime;
    if (existing != null) return existing;
    final created = IanvsRustRuntime();
    _runtime = created;
    _subscribeToRuntime(created);
    return created;
  }

  void _subscribeToRuntime(IanvsRustRuntime runtime) {
    _eventSubscription = runtime.events.listen(
      _handleRuntimeEvent,
      onError: _handleRuntimeStreamError,
    );
  }

  @override
  AcpAgentCapabilities? get capabilities => _capabilities;

  @override
  bool get supportsConcurrentPrompts => true;

  @override
  Stream<ChatPermissionRequest> get permissionRequests =>
      _permissionRequests.stream;

  @override
  Stream<ChatPermissionInvalidation> get permissionInvalidations =>
      _permissionInvalidations.stream;

  @override
  Stream<AcpAvailableCommandsUpdate> get availableCommandsUpdates =>
      _availableCommandsUpdates.stream;

  @override
  Future<AcpAvailableCommandsUpdate?> sessionAvailableCommands(
    String sessionId,
  ) async {
    _ensureOpen();
    final update = _availableCommandsBySession.remove(sessionId);
    if (update != null) _availableCommandsBySession[sessionId] = update;
    return update;
  }

  @override
  Future<void> connect() {
    try {
      _ensureOpen();
    } on Object catch (error, stackTrace) {
      return Future<void>.error(error, stackTrace);
    }
    if (_connected) return Future<void>.value();
    final existing = _connecting;
    if (existing != null) return _waitForConnection(existing);
    final completer = Completer<void>();
    _connecting = completer;
    unawaited(_startConnectionAttempt(completer));
    return _waitForConnection(completer);
  }

  Future<void> _startConnectionAttempt(Completer<void> completer) async {
    try {
      final providedMcpServers =
          await mcpServersProvider?.call() ?? const <Map<String, Object?>>[];
      if (_disposed ||
          completer.isCompleted ||
          !identical(_connecting, completer)) {
        return;
      }
      _runtimeInstance.startAgent(
        environmentPolicy: AcpEnvironmentPolicy.inheritAndOverride,
        agentName: agentName,
        persistenceIdentity: agentPersistenceId,
        persistenceAliases: agentPersistenceAliases,
        command: agentCommand,
        args: agentArgs,
        environment: AgentProcessEnvironment.resolve(
          command: agentCommand,
          overrides: envOverrides,
          inherited: inheritedProcessEnvironment,
        ),
        processCwd: agentCwd,
        sessionStorePath: sessionStorePath,
        sessionStoreMaxBytes: sessionStoreMaxBytes,
        sessionStoreRetentionDays: sessionStoreRetentionDays,
        mcpServers: <Map<String, Object?>>[
          ...mcpServers,
          ...providedMcpServers,
        ],
        permissionTimeout: permissionTimeout,
        enableFilesystemReadTextFile: enableFilesystemReadTextFile,
        enableFilesystemWriteTextFile: enableFilesystemWriteTextFile,
        allowFilesystemReadOutsideWorkspace:
            allowFilesystemReadOutsideWorkspace,
        enableTerminalProvider: enableTerminalProvider,
        maxTerminalHandles: maxTerminalHandles,
        maxTerminalHandlesPerSession: maxTerminalHandlesPerSession,
        terminalDefaultOutputByteLimit: terminalDefaultOutputByteLimit,
        terminalMaxOutputByteLimit: terminalMaxOutputByteLimit,
      );
    } on Object catch (error, stackTrace) {
      _completeConnectionError(completer, error, stackTrace);
    }
  }

  Future<void> _waitForConnection(Completer<void> completer) async {
    try {
      await completer.future.timeout(connectTimeout);
    } finally {
      if (completer.isCompleted && identical(_connecting, completer)) {
        _connecting = null;
      }
    }
  }

  void _completeConnection(Completer<void> completer) {
    if (!completer.isCompleted) completer.complete();
    if (identical(_connecting, completer)) _connecting = null;
  }

  void _completeConnectionError(
    Completer<void> completer,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    if (!completer.isCompleted) completer.completeError(error, stackTrace);
    if (identical(_connecting, completer)) _connecting = null;
  }

  @override
  Future<AgentSession> createSession({
    required String cwd,
    List<String> additionalDirectories = const <String>[],
  }) => _openSession(cwd, additionalDirectories);

  Future<AgentSession> _openSession(
    String cwd,
    List<String> additionalDirectories, {
    String? forkFrom,
  }) async {
    await connect();
    if (forkFrom != null && _capabilities?.session.fork != true) {
      throw UnsupportedError('Agent does not advertise session/fork.');
    }
    final directories = _additionalDirectoriesForRequest(additionalDirectories);
    final requestId = _requestId('create');
    final completer = Completer<AgentSession>();
    _pendingCreates[requestId] = completer;
    _createContexts[requestId] = (cwd: cwd, additionalDirectories: directories);
    try {
      if (forkFrom != null) {
        _runtimeInstance.forkSession(
          requestId: requestId,
          sessionId: forkFrom,
          cwd: cwd,
          additionalDirectories: directories,
        );
      } else {
        _runtimeInstance.createSession(
          requestId: requestId,
          cwd: cwd,
          additionalDirectories: directories,
        );
      }
    } on Object {
      _pendingCreates.remove(requestId);
      _createContexts.remove(requestId);
      rethrow;
    }
    return completer.future;
  }

  @override
  Stream<AgentEvent> sendPrompt({
    required String sessionId,
    required String prompt,
    List<PromptAttachment> attachments = const <PromptAttachment>[],
  }) {
    _ensureConnected();
    if (_promptStreams.containsKey(sessionId)) {
      return Stream<AgentEvent>.error(
        StateError('Session $sessionId already has an active prompt.'),
      );
    }
    final output = StreamController<AgentEvent>(sync: true);
    final requestId = _requestId('prompt');
    _promptStreams[sessionId] = output;
    _promptRequestIds[sessionId] = requestId;
    try {
      _runtimeInstance.prompt(
        requestId: requestId,
        sessionId: sessionId,
        text: prompt,
        attachments: attachments
            .map(
              (attachment) => <String, Object?>{
                'path': attachment.path,
                'name': attachment.name,
                if (attachment.mimeType != null)
                  'mimeType': attachment.mimeType,
                if (attachment.size != null) 'size': attachment.size,
                if (attachment.data != null) 'data': attachment.data,
                if (attachment.userApprovedOutsideWorkspace)
                  'userApprovedOutsideWorkspace': true,
                if (attachment.forceResourceLink) 'forceResourceLink': true,
              },
            )
            .toList(growable: false),
      );
    } on Object catch (error, stackTrace) {
      _promptStreams.remove(sessionId);
      _promptRequestIds.remove(sessionId);
      output.addError(error, stackTrace);
      unawaited(output.close());
    }
    return output.stream;
  }

  @override
  Future<void> cancel() async {
    _ensureConnected();
    if (_promptStreams.isEmpty) return;
    if (_promptStreams.length != 1) {
      throw StateError(
        'Multiple sessions have active prompts; cancel a specific session.',
      );
    }
    await cancelSession(sessionId: _promptStreams.keys.single);
  }

  @override
  Future<void> cancelSession({required String sessionId}) async {
    _ensureConnected();
    final normalizedSessionId = sessionId.trim();
    if (!_promptStreams.containsKey(normalizedSessionId)) return;
    _runtimeInstance.cancel(
      requestId: _requestId('cancel'),
      sessionId: normalizedSessionId,
    );
  }

  @override
  Future<void> respondToPermissionRequest({
    required String id,
    required ChatPermissionDecision decision,
    String? selectedOptionId,
  }) async {
    _ensureConnected();
    final request = _pendingPermissions[id];
    if (request == null) {
      throw StateError('Permission request $id is no longer pending.');
    }
    final selected =
        selectedOptionId ?? request.singleUseChoiceFor(decision)?.optionId;
    final projection = decision == ChatPermissionDecision.cancel
        ? const <String, Object?>{'decision': 'cancelled'}
        : selected == null
        ? throw StateError(
            'Permission request $id has no unambiguous option for '
            '${decision.name}.',
          )
        : <String, Object?>{'decision': 'selected', 'optionId': selected};
    _runtimeInstance.respondPermission(requestId: id, decision: projection);
    _pendingPermissions.remove(id);
  }

  @override
  Future<ChatSessionSettings> sessionSettings(String sessionId) async {
    _ensureConnected();
    return _settings[sessionId] ?? const ChatSessionSettings();
  }

  @override
  Future<bool> setSessionMode({
    required String sessionId,
    required String modeId,
  }) {
    _ensureConnected();
    final requestId = _requestId('mode');
    final completer = Completer<bool>();
    _pendingModes[requestId] = completer;
    try {
      _runtimeInstance.setMode(
        requestId: requestId,
        sessionId: sessionId,
        modeId: modeId,
      );
    } on Object {
      _pendingModes.remove(requestId);
      rethrow;
    }
    return completer.future;
  }

  @override
  Future<List<AcpProjectSessions>> listSessions() {
    _ensureConnected();
    if (_capabilities?.session.list != true) {
      return Future<List<AcpProjectSessions>>.error(
        StateError('ACP agent does not support session/list.'),
      );
    }
    final requestId = _requestId('list');
    final completer = Completer<List<AcpProjectSessions>>();
    _pendingCatalogs[requestId] = completer;
    try {
      _runtimeInstance.listSessions(requestId: requestId);
    } on Object {
      _pendingCatalogs.remove(requestId);
      rethrow;
    }
    return completer.future;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _invalidateAllPermissions(ChatPermissionInvalidationReason.disposed);
    _disposed = true;
    final error = StateError('Rust ACP client disposed.');
    final connecting = _connecting;
    _connecting = null;
    if (connecting != null && !connecting.isCompleted) {
      connecting.completeError(error);
    }
    for (final completer in _pendingCreates.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final completer in _pendingRestores.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final completer in _pendingCatalogs.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final completer in _pendingSessionLifecycle.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final completer in _pendingAuthentication.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final completer in _pendingModes.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final completer in _pendingConfigs.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    for (final output in _promptStreams.values) {
      output.addError(error);
      await output.close();
    }
    _pendingCreates.clear();
    _pendingRestores.clear();
    _restoreContexts.clear();
    _restoreRequestBySession.clear();
    _restoreNextSnapshotChunk.clear();
    _restoreStreamObservers.clear();
    _restoreStreamEventCounts.clear();
    _pendingCatalogs.clear();
    _pendingSessionLifecycle.clear();
    _pendingAuthentication.clear();
    _pendingModes.clear();
    _pendingConfigs.clear();
    _configRequestBySession.clear();
    _promptStreams.clear();
    _availableCommandsBySession.clear();
    _availableCommandsBytesBySession.clear();
    _availableCommandsCacheBytes = 0;
    await _eventSubscription?.cancel();
    final runtime = _runtime;
    if (runtime != null) await runtime.dispose();
    await _permissionRequests.close();
    await _permissionInvalidations.close();
    await _availableCommandsUpdates.close();
  }

  Future<AcpSessionRestoreSummary> _restoreSession({
    required String sessionId,
    required String cwd,
    required List<String> additionalDirectories,
    required bool replayHistory,
  }) {
    _ensureConnected();
    if (_capabilities?.loadSession != true &&
        _capabilities?.session.resume != true) {
      return Future<AcpSessionRestoreSummary>.error(
        StateError(
          'ACP agent does not support session/load or session/resume.',
        ),
      );
    }
    if (_restoreRequestBySession.containsKey(sessionId)) {
      return Future<AcpSessionRestoreSummary>.error(
        StateError('Session $sessionId is already being restored.'),
      );
    }
    final directories = _additionalDirectoriesForRequest(additionalDirectories);
    final requestId = _requestId('restore');
    final completer = Completer<AcpSessionRestoreSummary>();
    _pendingRestores[requestId] = completer;
    _restoreContexts[requestId] = (
      sessionId: sessionId,
      cwd: cwd,
      additionalDirectories: directories,
    );
    _restoreRequestBySession[sessionId] = requestId;
    _restoreNextSnapshotChunk[requestId] = 0;
    try {
      _runtimeInstance.restoreSession(
        requestId: requestId,
        sessionId: sessionId,
        cwd: cwd,
        additionalDirectories: directories,
        replayHistory: replayHistory,
      );
    } on Object {
      _clearPendingRestore(requestId);
      rethrow;
    }
    return completer.future;
  }

  @override
  Future<AcpSessionRestoreSummary> restoreSession({
    required String sessionId,
    required String cwd,
    List<String> additionalDirectories = const <String>[],
    bool replayHistory = true,
    required AcpSessionRestoreEventObserver onEvent,
  }) async {
    if (_restoreStreamObservers.containsKey(sessionId)) {
      throw StateError('Session $sessionId is already being streamed.');
    }
    _restoreStreamObservers[sessionId] = onEvent;
    _restoreStreamEventCounts[sessionId] = 0;
    try {
      return await _restoreSession(
        sessionId: sessionId,
        cwd: cwd,
        additionalDirectories: additionalDirectories,
        replayHistory: replayHistory,
      );
    } finally {
      _restoreStreamObservers.remove(sessionId);
      _restoreStreamEventCounts.remove(sessionId);
    }
  }

  @override
  Future<AgentSession> forkSession({
    required String sessionId,
    required String cwd,
    List<String> additionalDirectories = const <String>[],
  }) => _openSession(cwd, additionalDirectories, forkFrom: sessionId);

  @override
  Future<List<ChatConfigOption>> setConfigOption({
    required String sessionId,
    required String configId,
    required Object value,
  }) {
    _ensureConnected();
    final settings = _settings[sessionId];
    ChatConfigOption? option;
    for (final candidate
        in settings?.configOptions ?? const <ChatConfigOption>[]) {
      if (candidate.id == configId) {
        option = candidate;
        break;
      }
    }
    if (option == null) {
      return Future<List<ChatConfigOption>>.error(
        StateError('Unknown session config option: $configId'),
      );
    }
    if (_configRequestBySession.containsKey(sessionId)) {
      return Future<List<ChatConfigOption>>.error(
        StateError('Session $sessionId already has a config update in flight.'),
      );
    }
    final projectedValue = switch ((option.isBooleanOption, value)) {
      (true, bool value) => <String, Object?>{
        'type': 'boolean',
        'value': value,
      },
      (false, String value) when value.trim().isNotEmpty => <String, Object?>{
        'type': 'value_id',
        'value': value.trim(),
      },
      _ => null,
    };
    if (projectedValue == null) {
      return Future<List<ChatConfigOption>>.error(
        ArgumentError.value(
          value,
          'value',
          'does not match config option type',
        ),
      );
    }
    final requestId = _requestId('config');
    final completer = Completer<List<ChatConfigOption>>();
    _pendingConfigs[requestId] = completer;
    _configRequestBySession[sessionId] = requestId;
    try {
      _runtimeInstance.setConfigOption(
        requestId: requestId,
        sessionId: sessionId,
        configId: configId,
        value: projectedValue,
      );
    } on Object {
      _pendingConfigs.remove(requestId);
      _configRequestBySession.remove(sessionId);
      rethrow;
    }
    return completer.future;
  }

  @override
  Future<void> closeSession({required String sessionId}) {
    _ensureConnected();
    if (_capabilities?.session.close != true) {
      return Future<void>.error(
        StateError('ACP agent does not support session/close.'),
      );
    }
    return _sessionLifecycleOperation(
      operation: 'close',
      sessionId: sessionId,
      send: (requestId) => _runtimeInstance.closeSession(
        requestId: requestId,
        sessionId: sessionId,
      ),
    );
  }

  @override
  Future<void> deleteSession({required String sessionId}) {
    _ensureConnected();
    if (_capabilities?.session.delete != true) {
      return Future<void>.error(
        StateError('ACP agent does not support session/delete.'),
      );
    }
    return _sessionLifecycleOperation(
      operation: 'delete',
      sessionId: sessionId,
      send: (requestId) => _runtimeInstance.deleteSession(
        requestId: requestId,
        sessionId: sessionId,
      ),
    );
  }

  @override
  Future<void> authenticate({required String methodId}) {
    _ensureConnected();
    final advertised = _capabilities?.authMethods.any(
      (method) => method['id'] == methodId,
    );
    if (advertised != true) {
      return Future<void>.error(
        StateError('ACP agent did not advertise auth method $methodId.'),
      );
    }
    return _authenticationOperation(
      operation: 'authenticate',
      send: (requestId) => _runtimeInstance.authenticate(
        requestId: requestId,
        methodId: methodId,
      ),
    );
  }

  @override
  Future<void> logout() {
    _ensureConnected();
    if (_capabilities?.auth.logout != true) {
      return Future<void>.error(
        StateError('ACP agent does not support logout.'),
      );
    }
    return _authenticationOperation(
      operation: 'logout',
      send: (requestId) => _runtimeInstance.logout(requestId: requestId),
    );
  }

  void _handleRuntimeEvent(IanvsRuntimeEvent event) {
    if (_disposed) return;
    switch (event.type) {
      case IanvsRuntimeEventType.statusChanged:
        _handleStatus(event);
      case IanvsRuntimeEventType.sessionUpdate:
        _handleSessionUpdate(event.update!);
      case IanvsRuntimeEventType.renderUpdate:
        _handleRenderUpdate(event.renderUpdate!);
      case IanvsRuntimeEventType.renderSnapshotChunk:
        _handleRenderSnapshotChunk(event);
      case IanvsRuntimeEventType.sessionCatalog:
        _handleSessionCatalog(event);
      case IanvsRuntimeEventType.authenticationChanged:
        if (event.data['authenticated'] == false) {
          _clearAvailableCommandsCache(notify: true);
        }
        final requestId = event.requestId;
        if (requestId != null) {
          _pendingAuthentication.remove(requestId)?.complete();
        }
      case IanvsRuntimeEventType.permissionRequest:
        _handlePermissionRequest(event.permissionRequest!);
      case IanvsRuntimeEventType.runtimeError:
        _handleRuntimeError(event);
      case IanvsRuntimeEventType.stderrLog:
        final statusEvent = AgentEvent(
          type: AgentEventType.status,
          text: event.data['line'] as String? ?? '',
          metadata: const <String, Object?>{'kind': 'stderr'},
          timestamp: DateTime.now(),
        );
        // Stderr is process-global and carries no session identity. Preserve
        // the legacy single-prompt projection, but do not contaminate several
        // independent timelines when prompts overlap.
        if (_promptStreams.length == 1) {
          _promptStreams.values.single.add(statusEvent);
        }
      case IanvsRuntimeEventType.terminalAttached:
        _promptStreams[event.data['sessionId'] as String?]?.add(
          AgentEvent(
            type: AgentEventType.status,
            text: 'Terminal attached.',
            metadata: <String, Object?>{
              'kind': 'terminal',
              'terminalId': event.data['terminalId'],
              'command': event.data['command'],
              'cwd': event.data['cwd'],
            },
            timestamp: DateTime.now(),
          ),
        );
      case IanvsRuntimeEventType.terminalOutput:
        _promptStreams[event.data['sessionId'] as String?]?.add(
          AgentEvent(
            type: AgentEventType.status,
            text: event.data['data'] as String? ?? '',
            metadata: <String, Object?>{
              'kind': 'terminal_output',
              'terminalId': event.data['terminalId'],
            },
            timestamp: DateTime.now(),
          ),
        );
      case IanvsRuntimeEventType.terminalExited:
        final exit = _objectMap(event.data['exit']);
        _promptStreams[event.data['sessionId'] as String?]?.add(
          AgentEvent(
            type: AgentEventType.status,
            text: 'Terminal exited.',
            metadata: <String, Object?>{
              'kind': 'terminal_exited',
              'terminalId': event.data['terminalId'],
              ...?exit,
            },
            timestamp: DateTime.now(),
          ),
        );
      case IanvsRuntimeEventType.terminalReleased:
        _promptStreams[event.data['sessionId'] as String?]?.add(
          AgentEvent(
            type: AgentEventType.status,
            text: 'Terminal released.',
            metadata: <String, Object?>{
              'kind': 'terminal_released',
              'terminalId': event.data['terminalId'],
            },
            timestamp: DateTime.now(),
          ),
        );
    }
  }

  void _handleStatus(IanvsRuntimeEvent event) {
    switch (event.status) {
      case 'starting':
        _handledRuntimeFailure = null;
      case 'ready':
        _handledRuntimeFailure = null;
        _connected = true;
        _capabilities = _capabilitiesFromProjection(event.data['capabilities']);
        final completer = _connecting;
        if (completer != null) _completeConnection(completer);
      case 'failed':
        _connected = false;
        _clearAvailableCommandsCache(notify: true);
        _invalidateAllPermissions(
          ChatPermissionInvalidationReason.connectionClosed,
        );
        final detail =
            event.data['detail'] as String? ?? 'Rust ACP runtime failed.';
        _handledRuntimeFailure = detail;
        final error = StateError(detail);
        final completer = _connecting;
        if (completer != null) _completeConnectionError(completer, error);
        _failPendingOperations(error);
      case 'disposed':
        _connected = false;
        _clearAvailableCommandsCache(notify: true);
        _invalidateAllPermissions(ChatPermissionInvalidationReason.disposed);
      case 'recovering':
        _connected = false;
        _clearAvailableCommandsCache(notify: true);
        _invalidateAllPermissions(
          ChatPermissionInvalidationReason.connectionClosed,
        );
        _failPendingOperations(
          StateError(
            event.data['detail'] as String? ??
                'Rust ACP runtime is recovering the agent process.',
          ),
        );
      case 'stopped' || 'starting' || null:
        break;
    }
  }

  void _handleSessionUpdate(Map<String, Object?> update) {
    final sessionId = update['sessionId'] as String? ?? '';
    final kind = update['kind'] as String? ?? '';
    final requestId = update['requestId'] as String?;
    if (kind == 'session_created' && requestId != null) {
      final completer = _pendingCreates.remove(requestId);
      final context = _createContexts.remove(requestId);
      if (completer == null || context == null) return;
      final now = DateTime.now();
      final session = AgentSession(
        id: sessionId,
        cwd: context.cwd,
        additionalDirectories: context.additionalDirectories,
        createdAt: now,
        updatedAt: now,
        agentName: agentName,
      );
      _sessions[sessionId] = session;
      _settings[sessionId] = _settingsFromSessionCreated(
        _objectMap(update['payload']),
      );
      _pruneOrphanedAvailableCommands();
      completer.complete(session);
      return;
    }
    if (kind == 'session_restored' && requestId != null) {
      final completer = _pendingRestores.remove(requestId);
      final context = _restoreContexts.remove(requestId);
      _restoreNextSnapshotChunk.remove(requestId);
      if (context != null &&
          _restoreRequestBySession[context.sessionId] == requestId) {
        _restoreRequestBySession.remove(context.sessionId);
      }
      if (completer == null || context == null) return;
      if (context.sessionId != sessionId) {
        completer.completeError(
          StateError(
            'Rust restored session $sessionId for request bound to '
            '${context.sessionId}.',
          ),
        );
        return;
      }
      final now = DateTime.now();
      _sessions[sessionId] = AgentSession(
        id: sessionId,
        cwd: context.cwd,
        additionalDirectories: context.additionalDirectories,
        createdAt: now,
        updatedAt: now,
        agentName: agentName,
      );
      _settings[sessionId] = _settingsFromSessionCreated(
        _objectMap(update['payload']),
      );
      _pruneOrphanedAvailableCommands();
      final payload = _objectMap(update['payload']);
      completer.complete(
        AcpSessionRestoreSummary(
          eventCount: _restoreStreamEventCounts[sessionId] ?? 0,
          replayedHistory: payload?['replayedHistory'] as bool?,
        ),
      );
      return;
    }
    if (kind == 'session_restored' && requestId == null) {
      final payload = _objectMap(update['payload']);
      if (payload?['recoveredAfterRestart'] != true) return;
      final existing = _sessions[sessionId];
      final cwd = payload?['cwd'] as String? ?? existing?.cwd;
      if (cwd == null || cwd.isEmpty) return;
      final directories =
          (payload?['additionalDirectories'] as List? ??
                  existing?.additionalDirectories ??
                  const <Object?>[])
              .whereType<String>()
              .toList(growable: false);
      final now = DateTime.now();
      _sessions[sessionId] = AgentSession(
        id: sessionId,
        cwd: cwd,
        additionalDirectories: directories,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
        agentName: agentName,
        initialEvents: existing?.initialEvents ?? const <AgentEvent>[],
      );
      _settings[sessionId] = _settingsFromSessionCreated(payload);
      return;
    }
    if ((kind == 'session_closed' || kind == 'session_deleted') &&
        requestId != null) {
      _pendingSessionLifecycle.remove(requestId)?.complete();
      _sessions.remove(sessionId);
      _settings.remove(sessionId);
      _removeAvailableCommands(sessionId);
      _finishPrompt(sessionId);
      _invalidatePermissionsForSession(
        sessionId,
        ChatPermissionInvalidationReason.sessionClosed,
      );
      return;
    }
    if (kind == 'mode_changed') {
      final payload = _objectMap(update['payload']);
      final modeId = payload?['modeId'] as String?;
      if (modeId != null) {
        _settings[sessionId] =
            (_settings[sessionId] ?? const ChatSessionSettings())
                .withCurrentMode(modeId);
      }
      if (requestId != null) _pendingModes.remove(requestId)?.complete(true);
      return;
    }
    if (kind == 'config_changed') {
      final payload = _objectMap(update['payload']);
      final options = _configOptionsFromPayload(payload);
      _settings[sessionId] =
          (_settings[sessionId] ?? const ChatSessionSettings())
              .withPreferredConfigOptions(options);
      if (requestId != null) {
        _pendingConfigs.remove(requestId)?.complete(options);
        if (_configRequestBySession[sessionId] == requestId) {
          _configRequestBySession.remove(sessionId);
        }
      }
      return;
    }
    if (kind == 'commands_changed') {
      final mayBelongToPendingCreate = _pendingCreates.isNotEmpty;
      final mayBelongToPendingRestore = _restoreContexts.values.any(
        (context) => context.sessionId == sessionId,
      );
      if (!_sessions.containsKey(sessionId) &&
          !mayBelongToPendingCreate &&
          !mayBelongToPendingRestore) {
        return;
      }
      final payload = _objectMap(update['payload']);
      final rawCommands = payload?['availableCommands'];
      if (rawCommands is! List) {
        throw const FormatException(
          'Rust available commands payload must be a list.',
        );
      }
      final commands = <Map<String, Object?>>[];
      for (final rawCommand in rawCommands) {
        final command = _objectMap(rawCommand);
        final name = command?['name'];
        final description = command?['description'];
        final input = command?['input'];
        if (name is! String ||
            name.isEmpty ||
            description is! String ||
            (input != null && input is! Map)) {
          throw const FormatException('Invalid Rust available command.');
        }
        commands.add(<String, Object?>{
          'name': name,
          'description': description,
          if (input != null) 'input': _objectMap(input),
        });
      }
      var commandsUpdate = AcpAvailableCommandsUpdate(
        sessionId: sessionId,
        commands: commands,
      );
      if (!_cacheAvailableCommands(commandsUpdate)) {
        commandsUpdate = AcpAvailableCommandsUpdate(
          sessionId: sessionId,
          commands: const <Map<String, Object?>>[],
        );
        _removeAvailableCommands(sessionId);
      }
      _availableCommandsUpdates.add(commandsUpdate);
      return;
    }
    if (kind == 'permission_invalidated' && requestId != null) {
      final payload = _objectMap(update['payload']);
      final reason = _invalidationReason(payload?['reason']);
      if (reason != null) {
        _invalidatePermission(
          requestId: requestId,
          sessionId: sessionId,
          reason: reason,
        );
      }
      return;
    }
  }

  void _handleRenderSnapshotChunk(IanvsRuntimeEvent envelope) {
    final requestId = envelope.requestId;
    final sessionId = envelope.data['sessionId'];
    final chunkIndex = envelope.data['chunkIndex'];
    if (requestId == null || sessionId is! String || chunkIndex is! int) {
      throw const FormatException('Invalid Rust render snapshot chunk.');
    }
    final context = _restoreContexts[requestId];
    if (context == null || context.sessionId != sessionId) return;
    final expected = _restoreNextSnapshotChunk[requestId] ?? 0;
    if (chunkIndex != expected) {
      throw StateError(
        'Rust render snapshot chunk sequence for $requestId jumped from '
        '$expected to $chunkIndex.',
      );
    }
    _restoreNextSnapshotChunk[requestId] = expected + 1;
    for (final update in envelope.renderUpdates) {
      _dispatchRenderUpdate(update, expectedSessionId: sessionId);
    }
  }

  void _handleRenderUpdate(Map<String, Object?> update) {
    _dispatchRenderUpdate(update);
  }

  void _dispatchRenderUpdate(
    Map<String, Object?> update, {
    String? expectedSessionId,
  }) {
    final sessionId = update['sessionId'];
    if (sessionId is! String || sessionId.isEmpty) {
      throw const FormatException('Rust render update has no sessionId.');
    }
    if (expectedSessionId != null && sessionId != expectedSessionId) {
      throw StateError(
        'Rust render snapshot for $expectedSessionId contained $sessionId.',
      );
    }
    final event = _agentEventFromRenderUpdate(update);
    if (event == null) return;
    final restoreRequestId = _restoreRequestBySession[sessionId];
    if (restoreRequestId != null) {
      _restoreStreamObservers[sessionId]!(event);
      _restoreStreamEventCounts[sessionId] =
          (_restoreStreamEventCounts[sessionId] ?? 0) + 1;
      return;
    }
    _promptStreams[sessionId]?.add(event);
    if (update['kind'] == 'turn_completed') _finishPrompt(sessionId);
  }

  void _handleSessionCatalog(IanvsRuntimeEvent event) {
    final requestId = event.requestId;
    if (requestId == null) return;
    final completer = _pendingCatalogs.remove(requestId);
    if (completer == null) return;
    try {
      final entries = event.sessions.map((raw) {
        final sessionId = raw['sessionId'];
        final cwd = raw['cwd'];
        if (sessionId is! String || sessionId.isEmpty) {
          throw const FormatException(
            'Rust session catalog entry has no sessionId.',
          );
        }
        if (cwd is! String || cwd.isEmpty) {
          throw const FormatException('Rust session catalog entry has no cwd.');
        }
        final updatedAtRaw = raw['updatedAt'];
        return AcpSessionEntry(
          id: sessionId,
          cwd: cwd,
          title: normalizeSessionTitle(raw['title'] as String?) ?? sessionId,
          additionalDirectories:
              (raw['additionalDirectories'] as List? ?? const <Object?>[])
                  .whereType<String>()
                  .toList(growable: false),
          updatedAt: updatedAtRaw is String
              ? DateTime.tryParse(updatedAtRaw)?.toLocal()
              : null,
          meta: _objectMap(raw['meta']) ?? const <String, Object?>{},
        );
      });
      completer.complete(groupAcpSessionsByProject(entries));
    } on Object catch (error, stackTrace) {
      completer.completeError(error, stackTrace);
    }
  }

  AgentEvent? _agentEventFromRenderUpdate(Map<String, Object?> update) {
    final kind = update['kind'] as String? ?? '';
    final text = update['text'] as String? ?? '';
    final metadata = _objectMap(update['metadata']);
    return switch (kind) {
      'user_message' => AgentEvent(
        type: AgentEventType.userMessage,
        text: text,
        metadata: metadata ?? const <String, Object?>{},
        timestamp: DateTime.now(),
        trustedRenderProjection: true,
      ),
      'assistant_text' => AgentEvent(
        type: AgentEventType.agentTextDelta,
        text: text,
        metadata: metadata ?? const <String, Object?>{},
        timestamp: DateTime.now(),
        trustedRenderProjection: true,
      ),
      'thought' => AgentEvent(
        type: AgentEventType.status,
        text: text,
        metadata: const <String, Object?>{'kind': 'thought'},
        timestamp: DateTime.now(),
        trustedRenderProjection: true,
      ),
      'tool_call' => AgentEvent(
        type: AgentEventType.toolCall,
        text: text.isEmpty ? 'Tool call' : text,
        metadata: metadata ?? const <String, Object?>{},
        timestamp: DateTime.now(),
        trustedRenderProjection: true,
      ),
      'plan' => AgentEvent(
        type: AgentEventType.status,
        text: text.isEmpty ? 'Plan update' : text,
        metadata: <String, Object?>{'kind': 'plan', ...?metadata},
        timestamp: DateTime.now(),
        trustedRenderProjection: true,
      ),
      'turn_completed' => AgentEvent(
        type: AgentEventType.agentTextDone,
        text: '',
        metadata: <String, Object?>{
          'kind': 'turn',
          ..._normalizedTurnPayload(metadata, kind: kind),
        },
        timestamp: DateTime.now(),
        trustedRenderProjection: true,
      ),
      _ => null,
    };
  }

  Map<String, Object?> _normalizedTurnPayload(
    Map<String, Object?>? payload, {
    required String kind,
  }) {
    final normalized = <String, Object?>{...?payload};
    final rawStopReason = normalized['stopReason'];
    final stopReason = rawStopReason is String
        ? switch (rawStopReason.trim()) {
            'end_turn' => 'endTurn',
            'max_tokens' => 'maxTokens',
            'max_turn_requests' => 'maxTurnRequests',
            final value => value,
          }
        : kind == 'cancelled'
        ? 'cancelled'
        : null;
    if (stopReason != null && stopReason.isNotEmpty) {
      normalized['stopReason'] = stopReason;
    }
    return normalized;
  }

  void _handlePermissionRequest(Map<String, Object?> value) {
    final choices = (value['options'] as List? ?? const <Object?>[])
        .whereType<Map<dynamic, dynamic>>()
        .map(
          (raw) => ChatPermissionChoice(
            optionId: raw['optionId'] as String? ?? '',
            name: raw['label'] as String? ?? '',
            kind: raw['kind'] as String?,
          ),
        )
        .where((choice) => choice.optionId.isNotEmpty)
        .toList(growable: false);
    final request = ChatPermissionRequest(
      id: value['requestId']! as String,
      lifecycleId: value['requestId']! as String,
      title: value['title'] as String? ?? 'Permission requested',
      rationale: 'The Rust runtime blocked this action pending your choice.',
      sessionId: value['sessionId'] as String? ?? '',
      toolName: value['toolCallId'] as String? ?? 'agent_action',
      toolKind: value['toolKind'] as String?,
      options: choices.map((choice) => choice.name).toList(growable: false),
      choices: choices,
      requestedAt: DateTime.now(),
      metadata: <String, Object?>{
        if (value['rawInput'] != null) 'rawInput': value['rawInput'],
      },
    );
    _pendingPermissions[request.id] = request;
    _permissionRequests.add(request);
  }

  void _handleRuntimeError(IanvsRuntimeEvent event) {
    // Rust reports a terminal launch failure as a failed status followed by
    // its diagnostic error. A caller may retry between those stream events;
    // the old diagnostic must not reject that new connection attempt.
    if (event.requestId == null &&
        (event.errorCode == 'agent_runtime_failed' ||
            event.errorCode == 'session_store_failed') &&
        _handledRuntimeFailure != null &&
        event.errorMessage == _handledRuntimeFailure) {
      _handledRuntimeFailure = null;
      return;
    }
    final error = StateError(
      '${event.errorCode ?? 'rust_runtime_error'}: '
      '${event.errorMessage ?? 'Unknown Rust runtime error'}',
    );
    final requestId = event.requestId;
    if (requestId != null) {
      _pendingCreates.remove(requestId)?.completeError(error);
      _createContexts.remove(requestId);
      _pruneOrphanedAvailableCommands();
      final restore = _pendingRestores.remove(requestId);
      if (restore != null) {
        _clearPendingRestore(requestId, removeCompleter: false);
        restore.completeError(error);
      }
      _pendingCatalogs.remove(requestId)?.completeError(error);
      _pendingSessionLifecycle.remove(requestId)?.completeError(error);
      _pendingAuthentication.remove(requestId)?.completeError(error);
      _pendingModes.remove(requestId)?.completeError(error);
      final config = _pendingConfigs.remove(requestId);
      if (config != null) {
        _configRequestBySession.removeWhere((_, value) => value == requestId);
        config.completeError(error);
      }
      final session = _promptRequestIds.entries
          .where((entry) => entry.value == requestId)
          .map((entry) => entry.key)
          .firstOrNull;
      if (session != null) {
        _promptStreams[session]?.addError(error);
        _finishPrompt(session);
      }
    }
    if (!_connected) {
      final completer = _connecting;
      if (completer != null) _completeConnectionError(completer, error);
    }
  }

  void _handleRuntimeStreamError(Object error, StackTrace stackTrace) {
    _connected = false;
    _clearAvailableCommandsCache(notify: true);
    _invalidateAllPermissions(
      ChatPermissionInvalidationReason.connectionClosed,
    );
    final completer = _connecting;
    if (completer != null) {
      _completeConnectionError(completer, error, stackTrace);
    }
    _failPendingOperations(error, stackTrace);
  }

  void _failPendingOperations(Object error, [StackTrace? stackTrace]) {
    for (final completer in _pendingCreates.values) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
    for (final completer in _pendingRestores.values) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
    for (final completer in _pendingCatalogs.values) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
    for (final completer in _pendingSessionLifecycle.values) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
    for (final completer in _pendingAuthentication.values) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
    for (final completer in _pendingModes.values) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
    for (final completer in _pendingConfigs.values) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
    for (final output in _promptStreams.values) {
      output.addError(error, stackTrace);
      unawaited(output.close());
    }
    _pendingCreates.clear();
    _createContexts.clear();
    _pendingRestores.clear();
    _restoreContexts.clear();
    _restoreRequestBySession.clear();
    _restoreStreamObservers.clear();
    _restoreStreamEventCounts.clear();
    _pendingCatalogs.clear();
    _pendingSessionLifecycle.clear();
    _pendingAuthentication.clear();
    _pendingModes.clear();
    _pendingConfigs.clear();
    _configRequestBySession.clear();
    _promptStreams.clear();
    _promptRequestIds.clear();
    _pruneOrphanedAvailableCommands();
  }

  static const int _availableCommandsMaxCachedSessions = 64;
  static const int _availableCommandsMaxCachedBytes = 16 * 1024 * 1024;

  bool _cacheAvailableCommands(AcpAvailableCommandsUpdate update) {
    final retainedBytes = _availableCommandsRetainedBytes(update);
    if (retainedBytes > _availableCommandsMaxCachedBytes) return false;
    _removeAvailableCommands(update.sessionId);
    _availableCommandsBySession[update.sessionId] = update;
    _availableCommandsBytesBySession[update.sessionId] = retainedBytes;
    _availableCommandsCacheBytes += retainedBytes;
    while (_availableCommandsBySession.length >
            _availableCommandsMaxCachedSessions ||
        _availableCommandsCacheBytes > _availableCommandsMaxCachedBytes) {
      _removeAvailableCommands(_availableCommandsBySession.keys.first);
    }
    return _availableCommandsBySession.containsKey(update.sessionId);
  }

  int _availableCommandsRetainedBytes(AcpAvailableCommandsUpdate update) {
    var bytes = utf8.encode(update.sessionId).length;
    for (final command in update.commands) {
      for (final value in command.values) {
        if (value is String) {
          bytes += utf8.encode(value).length;
        } else if (value is Map) {
          for (final nestedValue in value.values) {
            if (nestedValue is String) {
              bytes += utf8.encode(nestedValue).length;
            }
          }
        }
      }
      bytes += 64;
    }
    return bytes;
  }

  void _removeAvailableCommands(String sessionId) {
    _availableCommandsBySession.remove(sessionId);
    _availableCommandsCacheBytes -=
        _availableCommandsBytesBySession.remove(sessionId) ?? 0;
  }

  void _clearAvailableCommandsCache({required bool notify}) {
    final sessionIds = notify
        ? _availableCommandsBySession.keys.toList(growable: false)
        : const <String>[];
    _availableCommandsBySession.clear();
    _availableCommandsBytesBySession.clear();
    _availableCommandsCacheBytes = 0;
    if (!notify || _disposed || _availableCommandsUpdates.isClosed) return;
    for (final sessionId in sessionIds) {
      _availableCommandsUpdates.add(
        AcpAvailableCommandsUpdate(
          sessionId: sessionId,
          commands: const <Map<String, Object?>>[],
        ),
      );
    }
  }

  void _pruneOrphanedAvailableCommands() {
    if (_pendingCreates.isNotEmpty) return;
    final pendingRestores = _restoreContexts.values
        .map((context) => context.sessionId)
        .toSet();
    for (final sessionId in _availableCommandsBySession.keys.toList()) {
      if (!_sessions.containsKey(sessionId) &&
          !pendingRestores.contains(sessionId)) {
        _removeAvailableCommands(sessionId);
      }
    }
  }

  void _finishPrompt(String sessionId) {
    final output = _promptStreams.remove(sessionId);
    _promptRequestIds.remove(sessionId);
    if (output != null) unawaited(output.close());
  }

  Future<void> _sessionLifecycleOperation({
    required String operation,
    required String sessionId,
    required void Function(String requestId) send,
  }) {
    final requestId = _requestId(operation);
    final completer = Completer<void>();
    _pendingSessionLifecycle[requestId] = completer;
    try {
      send(requestId);
    } on Object {
      _pendingSessionLifecycle.remove(requestId);
      rethrow;
    }
    return completer.future;
  }

  Future<void> _authenticationOperation({
    required String operation,
    required void Function(String requestId) send,
  }) {
    final requestId = _requestId(operation);
    final completer = Completer<void>();
    _pendingAuthentication[requestId] = completer;
    try {
      send(requestId);
    } on Object {
      _pendingAuthentication.remove(requestId);
      rethrow;
    }
    return completer.future;
  }

  void _clearPendingRestore(String requestId, {bool removeCompleter = true}) {
    if (removeCompleter) _pendingRestores.remove(requestId);
    final context = _restoreContexts.remove(requestId);
    if (context != null &&
        _restoreRequestBySession[context.sessionId] == requestId) {
      _restoreRequestBySession.remove(context.sessionId);
    }
    _restoreNextSnapshotChunk.remove(requestId);
  }

  AcpAgentCapabilities _capabilitiesFromProjection(Object? raw) {
    final projection = _objectMap(raw) ?? const <String, Object?>{};
    return AcpAgentCapabilities.fromInitialize(
      protocolVersion: projection['protocolVersion'] as int? ?? 1,
      agentCapabilities: <String, Object?>{
        'loadSession': projection['loadSession'] == true,
        'promptCapabilities': <String, Object?>{
          'image': projection['promptImage'] == true,
          'audio': projection['promptAudio'] == true,
          'embeddedContext': projection['embeddedContext'] == true,
        },
        'mcpCapabilities': <String, Object?>{
          'http': projection['mcpHttp'] == true,
          'sse': projection['mcpSse'] == true,
        },
        'auth': <String, Object?>{
          if (projection['logout'] == true) 'logout': const <String, Object?>{},
        },
        'sessionCapabilities': <String, Object?>{
          if (projection['listSessions'] == true)
            'list': const <String, Object?>{},
          if (projection['forkSession'] == true)
            'fork': const <String, Object?>{},
          if (projection['resumeSession'] == true)
            'resume': const <String, Object?>{},
          if (projection['closeSession'] == true)
            'close': const <String, Object?>{},
          if (projection['deleteSession'] == true)
            'delete': const <String, Object?>{},
          if (projection['additionalDirectories'] == true)
            'additionalDirectories': const <String, Object?>{},
        },
      },
      authMethods: projection['authMethods'] as List? ?? const <Object?>[],
      clientCapabilities: <String, dynamic>{
        'fs': <String, dynamic>{
          'readTextFile': projection['filesystemReadTextFile'] == true,
          'writeTextFile': projection['filesystemWriteTextFile'] == true,
        },
        'terminal': projection['terminal'] == true,
      },
      hasFsProvider:
          projection['filesystemReadTextFile'] == true ||
          projection['filesystemWriteTextFile'] == true,
      hasTerminalProvider: projection['terminal'] == true,
      allowReadOutsideWorkspace: false,
      agentInfo: <String, Object?>{'name': agentName},
      clientInfo: const <String, dynamic>{
        'name': 'ianvs-acp-core',
        'version': '0.1.0',
      },
    );
  }

  ChatSessionSettings _settingsFromSessionCreated(
    Map<String, Object?>? payload,
  ) {
    final configOptions = _configOptionsFromPayload(payload);
    final modes = _objectMap(payload?['modes']);
    var modeInfo = const ChatSessionModeInfo();
    if (modes != null) {
      final currentModeId = (modes['currentModeId'] as String? ?? '').trim();
      final rawModes = modes['availableModes'];
      if (currentModeId.isNotEmpty && rawModes is List) {
        final available = <ChatSessionMode>[];
        for (final raw in rawModes) {
          final mode = _objectMap(raw);
          final id = (mode?['id'] as String? ?? '').trim();
          if (id.isEmpty) {
            throw const FormatException('Rust session mode has no id.');
          }
          final label = (mode?['label'] as String? ?? '').trim();
          available.add(
            ChatSessionMode(id: id, name: label.isEmpty ? id : label),
          );
        }
        modeInfo = ChatSessionModeInfo(
          currentModeId: currentModeId,
          availableModes: List<ChatSessionMode>.unmodifiable(available),
        );
      }
    }
    return ChatSessionSettings(
      modes: modeInfo,
      configOptions: configOptions,
    ).withConfigOptionsPreference;
  }

  List<ChatConfigOption> _configOptionsFromPayload(
    Map<String, Object?>? payload,
  ) {
    final rawOptions = payload?['configOptions'];
    if (rawOptions == null) return const <ChatConfigOption>[];
    if (rawOptions is! List) {
      throw const FormatException(
        'Rust session config options must be a list.',
      );
    }
    final options = <ChatConfigOption>[];
    final ids = <String>{};
    for (final raw in rawOptions) {
      final option = _objectMap(raw);
      final id = (option?['id'] as String? ?? '').trim();
      final type = (option?['optionType'] as String? ?? '').trim();
      final current = option?['currentValue'];
      if (id.isEmpty ||
          !ids.add(id) ||
          (type != 'select' && type != 'boolean')) {
        throw const FormatException('Invalid Rust session config option.');
      }
      if ((type == 'select' && current is! String) ||
          (type == 'boolean' && current is! bool)) {
        throw const FormatException(
          'Invalid Rust session config current value.',
        );
      }
      final choices = <ChatConfigOptionChoice>[];
      final choiceValues = <String>{};
      for (final rawChoice
          in option?['options'] as List? ?? const <Object?>[]) {
        final choice = _objectMap(rawChoice);
        final value = (choice?['value'] as String? ?? '').trim();
        if (value.isEmpty || !choiceValues.add(value)) {
          throw const FormatException('Invalid Rust session config choice.');
        }
        final name = (choice?['name'] as String? ?? '').trim();
        choices.add(
          ChatConfigOptionChoice(
            value: value,
            name: name.isEmpty ? value : name,
            description: choice?['description'] as String?,
            groupId: choice?['groupId'] as String?,
            groupName: choice?['groupName'] as String?,
          ),
        );
      }
      if ((type == 'boolean' && choices.isNotEmpty) ||
          (type == 'select' && !choiceValues.contains(current))) {
        throw const FormatException('Invalid Rust session config choices.');
      }
      final name = (option?['name'] as String? ?? '').trim();
      options.add(
        ChatConfigOption(
          id: id,
          name: name.isEmpty ? id : name,
          type: type,
          currentValue: current.toString(),
          options: List<ChatConfigOptionChoice>.unmodifiable(choices),
          description: option?['description'] as String?,
          category: option?['category'] as String?,
        ),
      );
    }
    return List<ChatConfigOption>.unmodifiable(options);
  }

  String _requestId(String operation) => '$operation-${_nextRequestId++}';

  List<String> _additionalDirectoriesForRequest(List<String> override) {
    if (_capabilities?.session.additionalDirectories != true) {
      return const <String>[];
    }
    final result = <String>[];
    final seen = <String>{};
    for (final directory in override) {
      final trimmed = directory.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      result.add(trimmed);
    }
    return List<String>.unmodifiable(result);
  }

  void _invalidatePermission({
    required String requestId,
    required String sessionId,
    required ChatPermissionInvalidationReason reason,
  }) {
    final pending = _pendingPermissions[requestId];
    if (pending == null ||
        pending.lifecycleId != requestId ||
        pending.sessionId != sessionId) {
      return;
    }
    _pendingPermissions.remove(requestId);
    _permissionInvalidations.add(
      ChatPermissionInvalidation(
        requestId: requestId,
        lifecycleId: pending.lifecycleId,
        sessionId: pending.sessionId,
        reason: reason,
        invalidatedAt: DateTime.now(),
      ),
    );
  }

  void _invalidateAllPermissions(ChatPermissionInvalidationReason reason) {
    for (final pending in _pendingPermissions.values.toList(growable: false)) {
      _invalidatePermission(
        requestId: pending.id,
        sessionId: pending.sessionId,
        reason: reason,
      );
    }
  }

  void _invalidatePermissionsForSession(
    String sessionId,
    ChatPermissionInvalidationReason reason,
  ) {
    final requests = _pendingPermissions.values
        .where((request) => request.sessionId == sessionId)
        .toList(growable: false);
    for (final pending in requests) {
      _invalidatePermission(
        requestId: pending.id,
        sessionId: pending.sessionId,
        reason: reason,
      );
    }
  }

  ChatPermissionInvalidationReason? _invalidationReason(Object? raw) {
    return switch (raw) {
      'timed_out' => ChatPermissionInvalidationReason.timedOut,
      'prompt_ended' => ChatPermissionInvalidationReason.promptEnded,
      'prompt_cancelled' => ChatPermissionInvalidationReason.promptCancelled,
      'session_closed' => ChatPermissionInvalidationReason.sessionClosed,
      'connection_closed' => ChatPermissionInvalidationReason.connectionClosed,
      'disposed' => ChatPermissionInvalidationReason.disposed,
      _ => null,
    };
  }

  void _ensureOpen() {
    if (_disposed) throw StateError('Rust ACP client is disposed.');
  }

  void _ensureConnected() {
    _ensureOpen();
    if (!_connected) throw StateError('Rust ACP client is not connected.');
  }
}

Map<String, Object?>? _objectMap(Object? value) {
  if (value is! Map) return null;
  return value.map((key, value) => MapEntry(key.toString(), value));
}
