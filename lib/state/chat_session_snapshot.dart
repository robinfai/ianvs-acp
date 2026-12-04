part of 'chat_controller.dart';

class ArchivedSessionSnapshot {
  ArchivedSessionSnapshot({
    required AgentSession session,
    required bool wasCurrent,
    required List<ChatMessage> messages,
    required List<Map<String, Object?>> availableCommands,
    required Duration? lastLatency,
    required String? lastError,
    required ChatSessionSettings sessionSettings,
    required AcpSessionUsage? sessionUsage,
    required bool sessionSettingsLoading,
    required ConnectionStatus status,
    required int? activeSessionSettingsLoadId,
    bool timelineHistoryWasTruncated = false,
    acp.ChatInputBudget inputBudget = const acp.ChatInputBudget(),
  }) : this._prepared(
         _prepareArchivedSessionSnapshot(
           session: session,
           wasCurrent: wasCurrent,
           messages: messages,
           availableCommands: availableCommands,
           lastLatency: lastLatency,
           lastError: lastError,
           sessionSettings: sessionSettings,
           sessionUsage: sessionUsage,
           sessionSettingsLoading: sessionSettingsLoading,
           status: status,
           activeSessionSettingsLoadId: activeSessionSettingsLoadId,
           timelineHistoryWasTruncated: timelineHistoryWasTruncated,
           inputBudget: inputBudget,
         ),
       );

  ArchivedSessionSnapshot._prepared(_PreparedArchivedSessionSnapshot prepared)
    : session = prepared.session,
      wasCurrent = prepared.wasCurrent,
      messages = prepared.messages,
      availableCommands = prepared.availableCommands,
      lastLatency = prepared.lastLatency,
      lastError = prepared.lastError,
      sessionSettings = prepared.sessionSettings,
      sessionUsage = prepared.sessionUsage,
      sessionSettingsLoading = prepared.sessionSettingsLoading,
      status = prepared.status,
      activeSessionSettingsLoadId = prepared.activeSessionSettingsLoadId,
      timelineHistoryWasTruncated = prepared.timelineHistoryWasTruncated,
      retainedBytes = prepared.retainedBytes;

  bool _leaseIssued = false;
  Object? _leaseOwnerToken;
  int? _leaseId;
  VoidCallback? _releaseLease;

  final AgentSession session;
  final bool wasCurrent;
  final List<ChatMessage> messages;
  final List<Map<String, Object?>> availableCommands;
  final Duration? lastLatency;
  final String? lastError;
  final ChatSessionSettings sessionSettings;
  final AcpSessionUsage? sessionUsage;
  final bool sessionSettingsLoading;
  final ConnectionStatus status;
  final int? activeSessionSettingsLoadId;
  final bool timelineHistoryWasTruncated;
  final int retainedBytes;

  void _attachLease({
    required Object ownerToken,
    required int leaseId,
    required VoidCallback release,
  }) {
    if (_leaseIssued) {
      throw StateError('An archive snapshot lease can only be issued once.');
    }
    _leaseIssued = true;
    _leaseOwnerToken = ownerToken;
    _leaseId = leaseId;
    _releaseLease = release;
  }

  bool _hasActiveLease(Object ownerToken, int leaseId) {
    return _leaseIssued &&
        identical(_leaseOwnerToken, ownerToken) &&
        _leaseId == leaseId &&
        _releaseLease != null;
  }

  bool _consumeLease(Object ownerToken, int leaseId) {
    if (!_hasActiveLease(ownerToken, leaseId)) return false;
    _releaseOnce();
    return true;
  }

  void _releaseOnce() {
    final release = _releaseLease;
    if (release == null) return;
    _releaseLease = null;
    release();
  }

  /// Releases the controller-owned UI-state bytes when undo is no longer
  /// possible. Calling this more than once is harmless.
  void discard() {
    _releaseOnce();
  }
}

final class _PreparedArchivedSessionSnapshot {
  const _PreparedArchivedSessionSnapshot({
    required this.session,
    required this.wasCurrent,
    required this.messages,
    required this.availableCommands,
    required this.lastLatency,
    required this.lastError,
    required this.sessionSettings,
    required this.sessionUsage,
    required this.sessionSettingsLoading,
    required this.status,
    required this.activeSessionSettingsLoadId,
    required this.timelineHistoryWasTruncated,
    required this.retainedBytes,
  });

  final AgentSession session;
  final bool wasCurrent;
  final List<ChatMessage> messages;
  final List<Map<String, Object?>> availableCommands;
  final Duration? lastLatency;
  final String? lastError;
  final ChatSessionSettings sessionSettings;
  final AcpSessionUsage? sessionUsage;
  final bool sessionSettingsLoading;
  final ConnectionStatus status;
  final int? activeSessionSettingsLoadId;
  final bool timelineHistoryWasTruncated;
  final int retainedBytes;
}

_PreparedArchivedSessionSnapshot _prepareArchivedSessionSnapshot({
  required AgentSession session,
  required bool wasCurrent,
  required List<ChatMessage> messages,
  required List<Map<String, Object?>> availableCommands,
  required Duration? lastLatency,
  required String? lastError,
  required ChatSessionSettings sessionSettings,
  required AcpSessionUsage? sessionUsage,
  required bool sessionSettingsLoading,
  required ConnectionStatus status,
  required int? activeSessionSettingsLoadId,
  required bool timelineHistoryWasTruncated,
  required acp.ChatInputBudget inputBudget,
}) {
  inputBudget.validate();
  final prepared = _SessionViewSnapshot(
    session: session,
    messages: messages,
    availableCommands: availableCommands,
    lastLatency: lastLatency,
    lastError: lastError,
    sessionSettings: sessionSettings,
    sessionUsage: sessionUsage,
    sessionSettingsLoading: sessionSettingsLoading,
    status: status,
    activeSessionSettingsLoadId: activeSessionSettingsLoadId,
    timelineHistoryWasTruncated: timelineHistoryWasTruncated,
    inputBudget: inputBudget,
  );
  return _PreparedArchivedSessionSnapshot(
    session: prepared.session,
    wasCurrent: wasCurrent,
    messages: prepared.messages,
    availableCommands: prepared.availableCommands,
    lastLatency: prepared.lastLatency,
    lastError: prepared.lastError,
    sessionSettings: prepared.sessionSettings,
    sessionUsage: prepared.sessionUsage,
    sessionSettingsLoading: prepared.sessionSettingsLoading,
    status: prepared.status,
    activeSessionSettingsLoadId: prepared.activeSessionSettingsLoadId,
    timelineHistoryWasTruncated: prepared.timelineHistoryWasTruncated,
    retainedBytes: prepared.retainedBytes,
  );
}

class _SessionViewSnapshot {
  factory _SessionViewSnapshot({
    required AgentSession session,
    required List<ChatMessage> messages,
    required List<Map<String, Object?>> availableCommands,
    required Duration? lastLatency,
    required String? lastError,
    required ChatSessionSettings sessionSettings,
    required AcpSessionUsage? sessionUsage,
    required bool sessionSettingsLoading,
    required ConnectionStatus status,
    required int? activeSessionSettingsLoadId,
    bool timelineHistoryWasTruncated = false,
    required acp.ChatInputBudget inputBudget,
  }) {
    final frozenMessages = _freezeSnapshotMessages(messages, inputBudget);
    final copiedCommands = _copyAvailableCommands(
      availableCommands,
      inputBudget,
    );
    final copiedSettings = _copySessionSettings(sessionSettings, inputBudget);
    final copiedUsage = _copySessionUsage(sessionUsage);
    final copiedSession = _copyAgentSession(session, inputBudget);
    return _SessionViewSnapshot._(
      session: copiedSession,
      messages: frozenMessages,
      availableCommands: copiedCommands,
      lastLatency: lastLatency,
      lastError: lastError,
      sessionSettings: copiedSettings,
      sessionUsage: copiedUsage,
      sessionSettingsLoading: sessionSettingsLoading,
      status: status,
      activeSessionSettingsLoadId: activeSessionSettingsLoadId,
      timelineHistoryWasTruncated: timelineHistoryWasTruncated,
      retainedBytes: _estimateSessionViewRetainedBytes(
        messages: frozenMessages,
        availableCommands: copiedCommands,
        sessionSettings: copiedSettings,
        sessionUsage: copiedUsage,
        session: copiedSession,
        lastLatency: lastLatency,
        lastError: lastError,
        activeSessionSettingsLoadId: activeSessionSettingsLoadId,
        inputBudget: inputBudget,
      ),
    );
  }

  const _SessionViewSnapshot._({
    required this.session,
    required this.messages,
    required this.availableCommands,
    required this.lastLatency,
    required this.lastError,
    required this.sessionSettings,
    required this.sessionUsage,
    required this.sessionSettingsLoading,
    required this.status,
    required this.activeSessionSettingsLoadId,
    required this.timelineHistoryWasTruncated,
    required this.retainedBytes,
  });

  final AgentSession session;
  final List<ChatMessage> messages;
  final List<Map<String, Object?>> availableCommands;
  final Duration? lastLatency;
  final String? lastError;
  final ChatSessionSettings sessionSettings;
  final AcpSessionUsage? sessionUsage;
  final bool sessionSettingsLoading;
  final ConnectionStatus status;
  final int? activeSessionSettingsLoadId;
  final bool timelineHistoryWasTruncated;
  final int retainedBytes;
}

List<ChatMessage> _freezeSnapshotMessages(
  List<ChatMessage> source,
  acp.ChatInputBudget inputBudget,
) {
  try {
    final length = source.length;
    if (length < 0 || length > inputBudget.maxTimelineItems) {
      return const <ChatMessage>[];
    }
    final snapshot = <ChatMessage>[];
    for (var index = 0; index < length; index += 1) {
      snapshot.add(source[index]);
    }
    if (source.length != length) return const <ChatMessage>[];
    return List<ChatMessage>.unmodifiable(
      snapshot.map(
        (message) => message.projectionCopyForBudget(inputBudget, frozen: true),
      ),
    );
  } on Object {
    return const <ChatMessage>[];
  }
}

AgentSession _copyAgentSession(
  AgentSession session,
  acp.ChatInputBudget inputBudget,
) {
  try {
    return _copyAgentSessionStrict(session, inputBudget);
  } on Object {
    return AgentSession(
      id: session.id,
      cwd: session.cwd,
      createdAt: session.createdAt,
      title: session.title,
      titleOverride: session.titleOverride,
      updatedAt: session.updatedAt,
      agentName: session.agentName,
      sessionTemplateId: session.sessionTemplateId,
      sessionTemplateVersion: session.sessionTemplateVersion,
      pinned: session.pinned,
      archived: session.archived,
      unread: session.unread,
      localUnstarted: session.localUnstarted,
    );
  }
}

AgentSession _copyAgentSessionStrict(
  AgentSession session,
  acp.ChatInputBudget inputBudget,
) {
  final guard = acp.ChatStructuredUpdateGuard(
    budget: inputBudget,
    resource: 'session snapshot',
  );
  guard.consumeContainerNode(field: 'session');
  String? copyOptionalString(String? value, String field) {
    return value == null ? null : guard.copyString(value, field: field);
  }

  final id = guard.copyString(session.id, field: 'session id');
  final cwd = guard.copyString(session.cwd, field: 'session cwd');
  final rawDirectories = session.additionalDirectories;
  final directoryCount = guard.checkCollection(
    rawDirectories,
    field: 'additional directories',
  );
  guard.consumeContainerNode(field: 'additional directories');
  final directories = <String>[];
  for (var index = 0; index < directoryCount; index += 1) {
    guard.consumeEntry(field: 'additional directory');
    directories.add(
      guard.copyString(rawDirectories[index], field: 'additional directory'),
    );
  }
  if (rawDirectories.length != directoryCount) {
    throw const FormatException('Invalid session directory count.');
  }
  final eventsGuard = acp.ChatStructuredUpdateGuard(
    budget: inputBudget,
    resource: 'session initial events',
  )..consumeContainerNode(field: 'session');
  final events = _copyInitialEvents(
    session.initialEvents,
    inputBudget,
    eventsGuard,
  );
  final copied = AgentSession(
    id: id,
    cwd: cwd,
    createdAt: session.createdAt,
    additionalDirectories: List<String>.unmodifiable(directories),
    title: copyOptionalString(session.title, 'session title'),
    titleOverride: copyOptionalString(
      session.titleOverride,
      'session title override',
    ),
    updatedAt: session.updatedAt,
    agentName: copyOptionalString(session.agentName, 'session agent name'),
    sessionTemplateId: copyOptionalString(
      session.sessionTemplateId,
      'session template id',
    ),
    sessionTemplateVersion: session.sessionTemplateVersion,
    initialEvents: events,
    pinned: session.pinned,
    archived: session.archived,
    unread: session.unread,
    localUnstarted: session.localUnstarted,
  );
  _addAgentSessionRetainedBytes(
    0,
    acp.ChatRetainedSizeEstimator(
      budget: _retainedAccountingBudget(inputBudget),
    ),
    copied,
  );
  return copied;
}

List<AgentEvent> _copyInitialEvents(
  List<AgentEvent> source,
  acp.ChatInputBudget inputBudget,
  acp.ChatStructuredUpdateGuard guard,
) {
  final length = guard.checkCollection(source, field: 'initial events');
  guard.consumeContainerNode(field: 'initial events');
  final events = <AgentEvent>[];
  for (var index = 0; index < length; index += 1) {
    final event = source[index];
    final eventType = event.type;
    final eventText = event.text;
    final eventTimestamp = event.timestamp;
    final eventTimestampIsUtc = eventTimestamp?.isUtc ?? false;
    final eventMetadata = event.metadata;
    final rawOmissions = event.omissions;
    guard.consumeEntry(field: 'initial event');
    final text = guard.copyString(eventText, field: 'event text');
    final timestampMicros = eventTimestamp == null
        ? null
        : guard.copyScalar(
                eventTimestamp.microsecondsSinceEpoch,
                field: 'event timestamp',
              )
              as int;
    final timestamp = timestampMicros == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(
            timestampMicros,
            isUtc: eventTimestampIsUtc,
          );
    final metadata = projectionCopyChatMessageMetadataWithGuard(
      eventMetadata,
      inputBudget,
      guard,
    );
    final omissionCount = guard.checkCollection(
      rawOmissions,
      field: 'event omissions',
    );
    guard.consumeContainerNode(field: 'event omissions');
    final omissions = <acp.ChatInputOmission>[];
    for (
      var omissionIndex = 0;
      omissionIndex < omissionCount;
      omissionIndex += 1
    ) {
      final omission = rawOmissions[omissionIndex];
      guard.consumeEntry(field: 'event omission');
      final resource = guard.copyString(
        omission.resource,
        field: 'omission resource',
      );
      final truncated =
          guard.copyScalar(omission.truncated, field: 'omission truncated')
              as bool;
      final limit = omission.limit == null
          ? null
          : guard.copyScalar(omission.limit, field: 'omission limit') as int;
      final observedAtLeast = omission.observedAtLeast == null
          ? null
          : guard.copyScalar(
                  omission.observedAtLeast,
                  field: 'omission observed at least',
                )
                as int;
      omissions.add(
        acp.ChatInputOmission(
          reason: omission.reason,
          resource: resource,
          truncated: truncated,
          limit: limit,
          observedAtLeast: observedAtLeast,
        ),
      );
    }
    if (rawOmissions.length != omissionCount) {
      throw const FormatException('Invalid event omission count.');
    }
    events.add(
      AgentEvent(
        type: eventType,
        text: text,
        timestamp: timestamp,
        metadata: metadata,
        omissions: List<acp.ChatInputOmission>.unmodifiable(omissions),
      ),
    );
  }
  if (source.length != length) {
    throw const FormatException('Invalid initial event count.');
  }
  return List<AgentEvent>.unmodifiable(events);
}

List<Map<String, Object?>> _copyAvailableCommands(
  List<Map<String, Object?>> commands,
  acp.ChatInputBudget inputBudget,
) {
  try {
    final copied = acp.ChatStructuredUpdateGuard(
      budget: inputBudget,
      resource: 'available commands snapshot',
    ).copyJsonValue(commands, field: 'commands');
    if (copied is! List) return const <Map<String, Object?>>[];
    final result = <Map<String, Object?>>[];
    for (final command in copied) {
      if (command is! Map<String, Object?>) {
        return const <Map<String, Object?>>[];
      }
      result.add(command);
    }
    return List<Map<String, Object?>>.unmodifiable(result);
  } on Object {
    return const <Map<String, Object?>>[];
  }
}

ChatSessionSettings _copySessionSettings(
  ChatSessionSettings settings,
  acp.ChatInputBudget inputBudget,
) {
  try {
    final guard = acp.ChatStructuredUpdateGuard(
      budget: inputBudget,
      resource: 'session settings snapshot',
    );
    guard.consumeContainerNode(field: 'settings');
    final modesInfo = settings.modes;
    final rawModes = modesInfo.availableModes;
    final modeCount = guard.checkCollection(rawModes, field: 'modes');
    guard.consumeContainerNode(field: 'modes');
    final modes = <ChatSessionMode>[];
    for (var index = 0; index < modeCount; index += 1) {
      final mode = rawModes[index];
      guard.consumeEntry(field: 'mode');
      modes.add(
        ChatSessionMode(
          id: guard.copyString(mode.id, field: 'mode id'),
          name: guard.copyString(mode.name, field: 'mode name'),
        ),
      );
    }
    if (rawModes.length != modeCount) {
      throw const FormatException('Invalid session mode count.');
    }

    final copiedOptions = projectionCopyConfigOptionsWithGuard(
      settings.configOptions,
      guard,
      field: 'config options',
    );

    final rawOmissions = settings.omissions;
    final omissionCount = guard.checkCollection(
      rawOmissions,
      field: 'omissions',
    );
    guard.consumeContainerNode(field: 'omissions');
    final omissions = <acp.ChatInputOmission>[];
    for (var index = 0; index < omissionCount; index += 1) {
      guard.consumeEntry(field: 'omission');
      final omission = rawOmissions[index];
      final truncated =
          guard.copyScalar(omission.truncated, field: 'omission truncated')
              as bool;
      final limit = omission.limit == null
          ? null
          : guard.copyScalar(omission.limit, field: 'omission limit') as int;
      final observedAtLeast = omission.observedAtLeast == null
          ? null
          : guard.copyScalar(
                  omission.observedAtLeast,
                  field: 'omission observed at least',
                )
                as int;
      omissions.add(
        acp.ChatInputOmission(
          reason: omission.reason,
          resource: guard.copyString(
            omission.resource,
            field: 'omission resource',
          ),
          truncated: truncated,
          limit: limit,
          observedAtLeast: observedAtLeast,
        ),
      );
    }
    if (rawOmissions.length != omissionCount) {
      throw const FormatException('Invalid session omission count.');
    }
    final currentModeId = modesInfo.currentModeId;
    final truncated =
        guard.copyScalar(settings.truncated, field: 'settings truncated')
            as bool;
    return ChatSessionSettings(
      modes: ChatSessionModeInfo(
        currentModeId: currentModeId == null
            ? null
            : guard.copyString(currentModeId, field: 'current mode id'),
        availableModes: List<ChatSessionMode>.unmodifiable(modes),
      ),
      configOptions: copiedOptions,
      omissions: List<acp.ChatInputOmission>.unmodifiable(omissions),
      truncated: truncated,
    );
  } on Object {
    return const ChatSessionSettings();
  }
}

AcpSessionUsage? _copySessionUsage(AcpSessionUsage? usage) {
  if (usage == null) return null;
  final cost = usage.cost;
  return AcpSessionUsage(
    used: usage.used,
    size: usage.size,
    cost: cost == null
        ? null
        : AcpSessionUsageCost(amount: cost.amount, currency: cost.currency),
  );
}

int _estimateTimelineRetainedBytes(
  List<ChatMessage> messages, {
  int? precomputedMessageRetainedBytes,
}) {
  var retained = projectionAddRetainedListHostBytes(0, messages.length);
  if (precomputedMessageRetainedBytes case final messageBytes?) {
    return projectionCheckedRetainedAdd(retained, messageBytes);
  }
  for (final message in messages) {
    retained = projectionCheckedRetainedAdd(retained, message.retainedBytes);
  }
  return retained;
}

int _estimateSessionViewRetainedBytes({
  required List<ChatMessage> messages,
  required List<Map<String, Object?>> availableCommands,
  required ChatSessionSettings sessionSettings,
  required AcpSessionUsage? sessionUsage,
  required AgentSession session,
  required Duration? lastLatency,
  required String? lastError,
  required int? activeSessionSettingsLoadId,
  required acp.ChatInputBudget inputBudget,
  int? precomputedTimelineRetainedBytes,
}) {
  final estimator = acp.ChatRetainedSizeEstimator(
    budget: _retainedAccountingBudget(inputBudget),
  );
  var retained = projectionCheckedRetainedAdd(
    _sessionSnapshotHostRetainedBytes,
    precomputedTimelineRetainedBytes ??
        _estimateTimelineRetainedBytes(messages),
  );
  retained = _addAgentSessionRetainedBytes(retained, estimator, session);
  retained = projectionAddEstimatedRetainedBytes(
    retained,
    estimator,
    availableCommands,
  );
  if (lastLatency != null) {
    retained = projectionAddEstimatedRetainedBytes(
      retained,
      estimator,
      lastLatency.inMicroseconds,
    );
  }
  if (lastError != null) {
    retained = projectionAddEstimatedRetainedBytes(
      retained,
      estimator,
      lastError,
    );
  }
  retained = _addSessionSettingsRetainedBytes(
    retained,
    estimator,
    sessionSettings,
  );
  retained = _addSessionUsageRetainedBytes(retained, estimator, sessionUsage);
  if (activeSessionSettingsLoadId != null) {
    retained = projectionAddEstimatedRetainedBytes(
      retained,
      estimator,
      activeSessionSettingsLoadId,
    );
  }
  return retained;
}

acp.ChatInputBudget _retainedAccountingBudget(acp.ChatInputBudget inputBudget) {
  const defaults = acp.ChatInputBudget();
  int atLeastDefault(int value, int fallback) {
    return value < fallback ? fallback : value;
  }

  return acp.ChatInputBudget(
    maxMetadataDepth: atLeastDefault(
      inputBudget.maxMetadataDepth,
      defaults.maxMetadataDepth,
    ),
    maxMetadataNodes: atLeastDefault(
      inputBudget.maxMetadataNodes,
      defaults.maxMetadataNodes,
    ),
    maxMetadataEntries: atLeastDefault(
      inputBudget.maxMetadataEntries,
      defaults.maxMetadataEntries,
    ),
    maxCollectionItems: atLeastDefault(
      inputBudget.maxCollectionItems,
      defaults.maxCollectionItems,
    ),
    maxStructuredStringBytes: atLeastDefault(
      inputBudget.maxStructuredStringBytes,
      defaults.maxStructuredStringBytes,
    ),
  );
}

int _addAgentSessionRetainedBytes(
  int retained,
  acp.ChatRetainedSizeEstimator estimator,
  AgentSession session,
) {
  for (final value in <Object?>[
    session.id,
    session.cwd,
    session.createdAt.microsecondsSinceEpoch,
    session.additionalDirectories,
    if (session.title != null) session.title,
    if (session.titleOverride != null) session.titleOverride,
    if (session.updatedAt != null) session.updatedAt!.microsecondsSinceEpoch,
    if (session.agentName != null) session.agentName,
    if (session.sessionTemplateId != null) session.sessionTemplateId,
    if (session.sessionTemplateVersion != null) session.sessionTemplateVersion,
  ]) {
    retained = projectionAddEstimatedRetainedBytes(retained, estimator, value);
  }
  retained = projectionAddRetainedListHostBytes(
    retained,
    session.initialEvents.length,
  );
  for (final event in session.initialEvents) {
    retained = projectionCheckedRetainedAdd(
      retained,
      _agentEventHostRetainedBytes,
    );
    retained = projectionAddEstimatedRetainedBytes(
      retained,
      estimator,
      event.text,
    );
    if (event.timestamp != null) {
      retained = projectionAddEstimatedRetainedBytes(
        retained,
        estimator,
        event.timestamp!.microsecondsSinceEpoch,
      );
    }
    retained = projectionCheckedRetainedAdd(
      retained,
      projectionEstimateChatMetadataRetainedBytes(estimator, event.metadata),
    );
    retained = projectionAddInputOmissionsRetainedBytes(
      retained,
      estimator,
      event.omissions,
    );
  }
  return retained;
}

int _addSessionSettingsRetainedBytes(
  int retained,
  acp.ChatRetainedSizeEstimator estimator,
  ChatSessionSettings settings,
) {
  if (settings.modes.currentModeId != null) {
    retained = projectionAddEstimatedRetainedBytes(
      retained,
      estimator,
      settings.modes.currentModeId,
    );
  }
  retained = projectionAddRetainedListHostBytes(
    retained,
    settings.modes.availableModes.length,
  );
  for (final mode in settings.modes.availableModes) {
    retained = projectionCheckedRetainedAdd(
      retained,
      _sessionModeHostRetainedBytes,
    );
    retained = projectionAddEstimatedRetainedBytes(
      retained,
      estimator,
      mode.id,
    );
    retained = projectionAddEstimatedRetainedBytes(
      retained,
      estimator,
      mode.name,
    );
  }
  retained = projectionAddConfigOptionsRetainedBytes(
    retained,
    estimator,
    settings.configOptions,
  );
  retained = projectionAddInputOmissionsRetainedBytes(
    retained,
    estimator,
    settings.omissions,
  );
  return retained;
}

int _addSessionUsageRetainedBytes(
  int retained,
  acp.ChatRetainedSizeEstimator estimator,
  AcpSessionUsage? usage,
) {
  if (usage == null) return retained;
  retained = projectionCheckedRetainedAdd(
    retained,
    _sessionUsageHostRetainedBytes,
  );
  retained = projectionAddEstimatedRetainedBytes(
    retained,
    estimator,
    usage.used,
  );
  retained = projectionAddEstimatedRetainedBytes(
    retained,
    estimator,
    usage.size,
  );
  final cost = usage.cost;
  if (cost == null) return retained;
  retained = projectionCheckedRetainedAdd(
    retained,
    _sessionUsageHostRetainedBytes,
  );
  retained = projectionAddEstimatedRetainedBytes(
    retained,
    estimator,
    cost.amount,
  );
  return projectionAddEstimatedRetainedBytes(
    retained,
    estimator,
    cost.currency,
  );
}

final class _ArchiveLeases {
  final Object _archiveLeaseOwnerToken = Object();
  final Map<int, ArchivedSessionSnapshot> _archiveLeasesById =
      <int, ArchivedSessionSnapshot>{};
  int _nextArchiveLeaseId = 0;
  int retainedBytes = 0;

  void issue(ArchivedSessionSnapshot snapshot) {
    final leaseId = ++_nextArchiveLeaseId;
    _archiveLeasesById[leaseId] = snapshot;
    retainedBytes = projectionCheckedRetainedAdd(
      retainedBytes,
      snapshot.retainedBytes,
    );
    snapshot._attachLease(
      ownerToken: _archiveLeaseOwnerToken,
      leaseId: leaseId,
      release: () => _releaseArchiveLease(leaseId),
    );
  }

  bool owns(ArchivedSessionSnapshot snapshot, int leaseId) {
    return snapshot._hasActiveLease(_archiveLeaseOwnerToken, leaseId) &&
        identical(_archiveLeasesById[leaseId], snapshot);
  }

  bool consume(ArchivedSessionSnapshot snapshot, int leaseId) {
    if (!owns(snapshot, leaseId)) return false;
    return snapshot._consumeLease(_archiveLeaseOwnerToken, leaseId);
  }

  void _releaseArchiveLease(int leaseId) {
    final snapshot = _archiveLeasesById.remove(leaseId);
    if (snapshot == null) return;
    retainedBytes -= snapshot.retainedBytes;
  }

  void discardAll() {
    for (final snapshot in _archiveLeasesById.values.toList(growable: false)) {
      snapshot.discard();
    }
  }
}
