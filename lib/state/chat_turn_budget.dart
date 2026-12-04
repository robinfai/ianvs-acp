part of 'chat_controller.dart';

class _TurnBudgetState {
  _TurnBudgetState(acp.ChatInputBudget budget)
    : maxItems = budget.maxTurnItems,
      maxRetainedBytes = budget.maxTurnRetainedBytes,
      normalItemLimit = budget.maxTurnItems > 1 ? budget.maxTurnItems - 1 : 0,
      normalRetainedByteLimit = budget.maxTurnRetainedBytes > 1024
          ? budget.maxTurnRetainedBytes - 1024
          : 0,
      text = acp.ChatUtf8LineBudgetCounter(
        maxBytes: budget.maxMessageTextBytes,
        maxLines: budget.maxMessageTextLines,
        resource: 'message text',
      ),
      thought = acp.ChatUtf8LineBudgetCounter(
        maxBytes: budget.maxThoughtTextBytes,
        maxLines: budget.maxMessageTextLines,
        resource: 'thought text',
      );

  final int maxItems;
  final int maxRetainedBytes;
  final int normalItemLimit;
  final int normalRetainedByteLimit;
  final acp.ChatUtf8LineBudgetCounter text;
  final acp.ChatUtf8LineBudgetCounter thought;
  int items = 0;
  int retainedBytes = 0;
  bool overflowed = false;
  bool overflowMarkerPublished = false;
  bool textRootDrained = false;
  bool thoughtRootDrained = false;
  bool textCounterTouched = false;
  bool thoughtCounterTouched = false;
  bool mediaRootDrained = false;
  final Set<String> mediaOmissionKeys = <String>{};
  int mediaBytes = 0;
  int commandStateRetainedBytes = 0;
  int settingsStateRetainedBytes = 0;
  int sessionInfoStateRetainedBytes = 0;
  int usageStateRetainedBytes = 0;
  final Map<ChatMessage, int> messageRetainedBytes =
      HashMap<ChatMessage, int>.identity();
  ChatMessage? textTarget;
  ChatMessage? thoughtTarget;
  _PendingHighSurrogate? textPendingHigh;
  _PendingHighSurrogate? thoughtPendingHigh;
  final Set<ChatMessage> materializationTargets = <ChatMessage>{};
}

class _PendingHighSurrogate {
  const _PendingHighSurrogate({required this.target, required this.codeUnit});

  final ChatMessage target;
  final int codeUnit;
}

extension _TurnBudgetProjection on ChatController {
  ChatMessage _prepareOwnedMessage(ChatMessage message, {required int turnId}) {
    if (message.projectionOwnerToken != null || message.turnId != null) {
      throw StateError('Cannot admit an already-owned chat message.');
    }
    final owned = message.projectionCopyForBudget(
      inputBudget,
      frozen: false,
      preserveTurnId: false,
    );
    owned.projectionClaimOwnership(_messageOwnerToken, turnId);
    return owned;
  }

  ChatMessage? _appendTimelineMessage(
    ChatMessage message, {
    bool allowCompleteTurnEviction = true,
  }) {
    final owned = _prepareOwnedMessage(
      message,
      turnId: _activeTurnId ?? ++_nextTurnId,
    );
    return _appendOwnedTimelineMessage(
          owned,
          allowCompleteTurnEviction: allowCompleteTurnEviction,
        )
        ? owned
        : null;
  }

  bool _appendOwnedTimelineMessage(
    ChatMessage message, {
    bool allowCompleteTurnEviction = true,
  }) {
    message.projectionRequireOwner(_messageOwnerToken);
    if (!_canFitActiveMessageRetainedDelta(
      message.retainedBytes + projectionRetainedListItemHostBytes,
      allowCompleteTurnEviction: allowCompleteTurnEviction,
    )) {
      return false;
    }
    _mutateMessages(() => _messages.add(message));
    return true;
  }

  bool _canFitActiveMessageRetainedDelta(
    int retainedDelta, {
    bool allowCompleteTurnEviction = true,
  }) {
    if (_currentSession == null) return true;
    if (_uiStateTransactionDepth > 0) {
      _recomputeActiveUiStateRetainedBytes();
    }
    var projected = projectionCheckedRetainedAdd(
      projectionCheckedRetainedAdd(
        _activeUiStateRetainedBytes,
        _archiveLeases.retainedBytes,
      ),
      retainedDelta,
    );
    if (projected <= inputBudget.maxUiStateBytes) return true;
    if (!allowCompleteTurnEviction) return false;
    for (final message in _messages) {
      if (_isHistoryMarker(message)) continue;
      final turnId = message.turnId;
      if (turnId == null || turnId == _activeTurnId) continue;
      projected -= message.retainedBytes + projectionRetainedListItemHostBytes;
      if (projected <= inputBudget.maxUiStateBytes) return true;
    }
    final historyMarker = _messages.where(_isHistoryMarker).firstOrNull;
    if (historyMarker != null) {
      projected -=
          historyMarker.retainedBytes + projectionRetainedListItemHostBytes;
    }
    return projected <= inputBudget.maxUiStateBytes;
  }

  bool _canFitTimelineReplacement(
    int index,
    ChatMessage replacement, {
    required int turnId,
  }) {
    if (_currentSession == null) return true;
    if (_uiStateTransactionDepth > 0) {
      _recomputeActiveUiStateRetainedBytes();
    }
    final previous = _messages[index];
    var projected =
        _activeUiStateRetainedBytes +
        _archiveLeases.retainedBytes -
        previous.retainedBytes +
        replacement.retainedBytes;
    if (projected <= inputBudget.maxUiStateBytes) return true;
    for (
      var messageIndex = 0;
      messageIndex < _messages.length;
      messageIndex++
    ) {
      if (messageIndex == index) continue;
      final message = _messages[messageIndex];
      if (_isHistoryMarker(message)) continue;
      final messageTurnId = message.turnId;
      if (messageTurnId == null || messageTurnId == turnId) continue;
      projected -= message.retainedBytes + projectionRetainedListItemHostBytes;
      if (projected <= inputBudget.maxUiStateBytes) return true;
    }
    final historyMarker = _messages.where(_isHistoryMarker).firstOrNull;
    if (historyMarker != null) {
      projected -=
          historyMarker.retainedBytes + projectionRetainedListItemHostBytes;
    }
    return projected <= inputBudget.maxUiStateBytes;
  }

  bool _replaceTimelineMessage(
    int index,
    ChatMessage replacement, {
    required int turnId,
  }) {
    replacement.projectionRequireOwner(_messageOwnerToken);
    if (!_canFitTimelineReplacement(index, replacement, turnId: turnId)) {
      return false;
    }
    _mutateMessages(() => _messages[index] = replacement);
    return true;
  }

  void _replaceAllMessages(Iterable<ChatMessage> replacements) {
    final copied = <ChatMessage>[];
    final copiedTurnIds = <int, int>{};
    for (final message in replacements) {
      final previousTurnId = message.turnId;
      final turnId = previousTurnId == null
          ? ++_nextTurnId
          : copiedTurnIds.putIfAbsent(previousTurnId, () => ++_nextTurnId);
      final owned = message.projectionCopyForBudget(
        inputBudget,
        frozen: false,
        preserveTurnId: false,
      );
      owned.projectionClaimOwnership(_messageOwnerToken, turnId);
      copied.add(owned);
    }
    _mutateMessages(() {
      _messages
        ..clear()
        ..addAll(copied);
    });
    if (_messages.any(_isHistoryMarker)) {
      _timelineHistoryWasTruncated = true;
    }
  }

  void _clearMessages() {
    if (_messages.isNotEmpty) _mutateMessages(_messages.clear);
    if (_queuedPrompts.isNotEmpty) {
      _queuedPrompts.clear();
      _dispatchingQueuedPrompt = false;
      _guidanceInterruptionRunning = false;
    }
  }

  void _mutateMessages(VoidCallback mutation, {bool enforceBudget = true}) {
    mutation();
    messagesRevision += 1;
    _activeTimelineRetainedBytes = _estimateTimelineRetainedBytes(_messages);
    if (enforceBudget) {
      _enforceTimelineBudget();
      _refreshActiveUiStateBudget();
    }
  }

  bool get _timelineIsOverBudget {
    return _messages.length > inputBudget.maxTimelineItems ||
        _activeTimelineRetainedBytes > inputBudget.maxTimelineBytes;
  }

  bool _isHistoryMarker(ChatMessage message) {
    return message.omissions.any(
      (omission) => omission.resource == 'timeline history',
    );
  }

  void _enforceTimelineBudget() {
    if (_enforcingTimelineBudget) return;
    _enforcingTimelineBudget = true;
    var removedHistory = false;
    try {
      while (_timelineIsOverBudget) {
        int? oldestTurnId;
        for (final message in _messages) {
          if (_isHistoryMarker(message)) continue;
          final turnId = message.turnId;
          if (turnId == null || turnId == _activeTurnId) continue;
          oldestTurnId = turnId;
          break;
        }
        if (oldestTurnId == null) break;
        _mutateMessages(
          () => _messages.removeWhere(
            (message) => message.turnId == oldestTurnId,
          ),
          enforceBudget: false,
        );
        removedHistory = true;
        _timelineHistoryWasTruncated = true;
      }
      if (removedHistory && !_messages.any(_isHistoryMarker)) {
        final marker = _prepareOwnedMessage(
          ChatMessage(
            role: ChatMessageRole.status,
            text: '',
            omissions: <acp.ChatInputOmission>[
              acp.ChatInputOmission(
                reason: acp.ChatInputOmissionReason.inputLimit,
                resource: 'timeline history',
                truncated: true,
                limit: _messages.length > inputBudget.maxTimelineItems
                    ? inputBudget.maxTimelineItems
                    : inputBudget.maxTimelineBytes,
                observedAtLeast: _messages.length > inputBudget.maxTimelineItems
                    ? inputBudget.maxTimelineItems + 1
                    : inputBudget.maxTimelineBytes + 1,
              ),
            ],
            inputBudget: inputBudget,
          ),
          turnId: ++_nextTurnId,
        );
        _mutateMessages(
          () => _messages.insert(0, marker),
          enforceBudget: false,
        );
      }
      while (_timelineIsOverBudget) {
        int? oldestTurnId;
        for (final message in _messages) {
          if (_isHistoryMarker(message)) continue;
          final turnId = message.turnId;
          if (turnId == null || turnId == _activeTurnId) continue;
          oldestTurnId = turnId;
          break;
        }
        if (oldestTurnId == null) break;
        _mutateMessages(
          () => _messages.removeWhere(
            (message) => message.turnId == oldestTurnId,
          ),
          enforceBudget: false,
        );
      }
      if (_timelineIsOverBudget) {
        final markerIndex = _messages.indexWhere(_isHistoryMarker);
        if (markerIndex >= 0) {
          _mutateMessages(
            () => _messages.removeAt(markerIndex),
            enforceBudget: false,
          );
        }
      }
    } finally {
      _enforcingTimelineBudget = false;
    }
  }

  ChatMessage? _addTurnMessage(ChatMessage message) {
    final turnBudget = _ensureTurnBudget();
    final owned = _prepareOwnedMessage(message, turnId: _activeTurnId!);
    final retainedBytes = owned.retainedBytes;
    if (turnBudget.items >= turnBudget.normalItemLimit) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'turn items',
        limit: turnBudget.normalItemLimit,
        observedAtLeast: turnBudget.normalItemLimit + 1,
      );
      return null;
    }
    if (retainedBytes >
        turnBudget.normalRetainedByteLimit - turnBudget.retainedBytes) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'turn retained bytes',
        limit: turnBudget.normalRetainedByteLimit,
        observedAtLeast: turnBudget.normalRetainedByteLimit + 1,
      );
      return null;
    }
    if (!_appendOwnedTimelineMessage(owned)) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'UI state retained bytes',
        limit: inputBudget.maxUiStateBytes,
        observedAtLeast: inputBudget.maxUiStateBytes + 1,
      );
      return null;
    }
    turnBudget.items += 1;
    turnBudget.retainedBytes += retainedBytes;
    turnBudget.messageRetainedBytes[owned] = retainedBytes;
    _markAgentEventMessageAccepted(owned);
    return owned;
  }

  bool _replaceTurnMessage(int index, ChatMessage replacement) {
    final turnBudget = _ensureTurnBudget();
    final previous = messages[index];
    final previousRetained = turnBudget.messageRetainedBytes[previous];
    final ownedReplacement = _prepareOwnedMessage(
      replacement,
      turnId: _activeTurnId!,
    );
    final replacementRetained = ownedReplacement.retainedBytes;
    if (previousRetained == null) {
      if (turnBudget.items >= turnBudget.normalItemLimit) {
        _recordTurnOverflow(
          turnBudget,
          resource: 'turn items',
          limit: turnBudget.normalItemLimit,
          observedAtLeast: turnBudget.normalItemLimit + 1,
        );
        return false;
      }
      if (replacementRetained >
          turnBudget.normalRetainedByteLimit - turnBudget.retainedBytes) {
        _recordTurnOverflow(
          turnBudget,
          resource: 'turn retained bytes',
          limit: turnBudget.normalRetainedByteLimit,
          observedAtLeast: turnBudget.normalRetainedByteLimit + 1,
        );
        return false;
      }
      if (!_replaceTimelineMessage(
        index,
        ownedReplacement,
        turnId: _activeTurnId!,
      )) {
        _recordTurnOverflow(
          turnBudget,
          resource: 'UI state retained bytes',
          limit: inputBudget.maxUiStateBytes,
          observedAtLeast: inputBudget.maxUiStateBytes + 1,
        );
        return false;
      }
      turnBudget.items += 1;
      turnBudget.retainedBytes += replacementRetained;
      turnBudget.messageRetainedBytes[ownedReplacement] = replacementRetained;
      _markAgentEventMessageAccepted(ownedReplacement);
      return true;
    }
    final delta = replacementRetained - previousRetained;
    if (delta > 0 &&
        delta > turnBudget.normalRetainedByteLimit - turnBudget.retainedBytes) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'turn retained bytes',
        limit: turnBudget.normalRetainedByteLimit,
        observedAtLeast: turnBudget.normalRetainedByteLimit + 1,
      );
      return false;
    }
    if (!_replaceTimelineMessage(
      index,
      ownedReplacement,
      turnId: _activeTurnId!,
    )) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'UI state retained bytes',
        limit: inputBudget.maxUiStateBytes,
        observedAtLeast: inputBudget.maxUiStateBytes + 1,
      );
      return false;
    }
    turnBudget.messageRetainedBytes.remove(previous);
    turnBudget.messageRetainedBytes[ownedReplacement] = replacementRetained;
    turnBudget.retainedBytes += delta;
    _markAgentEventMessageAccepted(ownedReplacement);
    return true;
  }

  bool _replaceTurnCommands(
    List<Map<String, Object?>> commands, {
    bool markAccepted = true,
  }) {
    final copied = _copyAvailableCommands(commands, inputBudget);
    final nextRetained = copied.isEmpty
        ? 0
        : acp.ChatRetainedSizeEstimator(budget: inputBudget).estimate(copied);
    final turnBudget = _ensureTurnBudget();
    final previousCommands = _availableCommands;
    if (!_canAdmitAuxiliaryUiState(
      apply: () => _availableCommands = copied,
      rollback: () => _availableCommands = previousCommands,
    )) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'UI state retained bytes',
        limit: inputBudget.maxUiStateBytes,
        observedAtLeast: inputBudget.maxUiStateBytes + 1,
      );
      return false;
    }
    return _replaceTurnState(
      turnBudget,
      previousRetained: turnBudget.commandStateRetainedBytes,
      nextRetained: nextRetained,
      commit: () {
        if (!_tryReplaceAvailableCommands(copied)) return false;
        turnBudget.commandStateRetainedBytes = nextRetained;
        return true;
      },
      clear: () {
        _tryReplaceAvailableCommands(const <Map<String, Object?>>[]);
        turnBudget.commandStateRetainedBytes = 0;
      },
      markAccepted: markAccepted,
    );
  }

  bool _replaceTurnSettings(
    ChatSessionSettings settings, {
    bool markAccepted = true,
  }) {
    final copied = _copySessionSettings(settings, inputBudget);
    final hasState =
        copied.modes.currentModeId != null ||
        copied.modes.availableModes.isNotEmpty ||
        copied.configOptions.isNotEmpty ||
        copied.omissions.isNotEmpty ||
        copied.truncated;
    final nextRetained = hasState
        ? _addSessionSettingsRetainedBytes(
            _sessionSettingsStateHostRetainedBytes,
            acp.ChatRetainedSizeEstimator(budget: inputBudget),
            copied,
          )
        : 0;
    final turnBudget = _ensureTurnBudget();
    final previousSettings = _sessionSettings;
    if (!_canAdmitAuxiliaryUiState(
      apply: () => _sessionSettings = copied,
      rollback: () => _sessionSettings = previousSettings,
    )) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'UI state retained bytes',
        limit: inputBudget.maxUiStateBytes,
        observedAtLeast: inputBudget.maxUiStateBytes + 1,
      );
      return false;
    }
    return _replaceTurnState(
      turnBudget,
      previousRetained: turnBudget.settingsStateRetainedBytes,
      nextRetained: nextRetained,
      commit: () {
        if (!_tryReplaceSessionSettings(copied)) return false;
        turnBudget.settingsStateRetainedBytes = nextRetained;
        return true;
      },
      clear: () {
        _tryReplaceSessionSettings(const ChatSessionSettings());
        turnBudget.settingsStateRetainedBytes = 0;
      },
      markAccepted: markAccepted,
    );
  }

  bool _replaceTurnState(
    _TurnBudgetState turnBudget, {
    required int previousRetained,
    required int nextRetained,
    required bool Function() commit,
    required VoidCallback clear,
    bool clearOnFailure = true,
    bool markAccepted = true,
  }) {
    final previousItems = previousRetained == 0 ? 0 : 1;
    final nextItems = nextRetained == 0 ? 0 : 1;
    final retainedWithoutPrevious = turnBudget.retainedBytes - previousRetained;
    final itemsWithoutPrevious = turnBudget.items - previousItems;
    final itemOverflow =
        nextItems > turnBudget.normalItemLimit - itemsWithoutPrevious;
    final retainedOverflow =
        nextRetained >
        turnBudget.normalRetainedByteLimit - retainedWithoutPrevious;
    if (itemOverflow || retainedOverflow) {
      if (clearOnFailure) {
        turnBudget.items = itemsWithoutPrevious;
        turnBudget.retainedBytes = retainedWithoutPrevious;
        clear();
      }
      _recordTurnOverflow(
        turnBudget,
        resource: itemOverflow ? 'turn items' : 'turn retained bytes',
        limit: itemOverflow
            ? turnBudget.normalItemLimit
            : turnBudget.normalRetainedByteLimit,
        observedAtLeast:
            (itemOverflow
                ? turnBudget.normalItemLimit
                : turnBudget.normalRetainedByteLimit) +
            1,
      );
      return false;
    }
    if (!commit()) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'UI state retained bytes',
        limit: inputBudget.maxUiStateBytes,
        observedAtLeast: inputBudget.maxUiStateBytes + 1,
      );
      return false;
    }
    turnBudget.items = itemsWithoutPrevious + nextItems;
    turnBudget.retainedBytes = retainedWithoutPrevious + nextRetained;
    if (markAccepted) _markAgentEventAccepted();
    return true;
  }

  void _clearTurnCommandState() {
    final turnBudget = _ensureTurnBudget();
    final retained = turnBudget.commandStateRetainedBytes;
    if (retained > 0) {
      turnBudget.commandStateRetainedBytes = 0;
      turnBudget.retainedBytes -= retained;
      turnBudget.items -= 1;
    }
    availableCommands = const <Map<String, Object?>>[];
    _resetAgentEventAcceptedProjection();
  }

  void _clearTurnSettingsState() {
    final turnBudget = _ensureTurnBudget();
    final retained = turnBudget.settingsStateRetainedBytes;
    if (retained > 0) {
      turnBudget.settingsStateRetainedBytes = 0;
      turnBudget.retainedBytes -= retained;
      turnBudget.items -= 1;
    }
    sessionSettings = const ChatSessionSettings();
    _resetAgentEventAcceptedProjection();
  }

  void _resetAgentEventAcceptedProjection() {
    if (!_trackingAgentEvent) return;
    _eventPayloadAccepted = false;
    _eventAcceptedText = '';
    _eventHasMessageProjection = false;
    _eventAcceptedMetadata = const <String, Object?>{};
    _eventAcceptedOmissions = const <acp.ChatInputOmission>[];
    _eventAcceptedTextOmission = null;
  }

  ({AcpSessionUsage? usage, String? invalidResource}) _replaceTurnUsage(
    Map<String, Object?> metadata,
  ) {
    final used = _intFromObject(metadata['used']);
    final size = _intFromObject(metadata['size']);
    if (used == null || size == null || used < 0 || size <= 0) {
      return (usage: null, invalidResource: 'usage values');
    }
    final costResult = _usageCostFromObject(metadata['cost']);
    if (!costResult.valid) {
      return (usage: null, invalidResource: 'usage cost');
    }
    final next = AcpSessionUsage(used: used, size: size, cost: costResult.cost);
    final retained = _addSessionUsageRetainedBytes(
      0,
      acp.ChatRetainedSizeEstimator(budget: inputBudget),
      next,
    );
    final turnBudget = _ensureTurnBudget();
    final previousUsage = _sessionUsage;
    if (!_canAdmitAuxiliaryUiState(
      apply: () => _sessionUsage = next,
      rollback: () => _sessionUsage = previousUsage,
    )) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'UI state retained bytes',
        limit: inputBudget.maxUiStateBytes,
        observedAtLeast: inputBudget.maxUiStateBytes + 1,
      );
      return (usage: null, invalidResource: null);
    }
    final accepted = _replaceTurnState(
      turnBudget,
      previousRetained: turnBudget.usageStateRetainedBytes,
      nextRetained: retained,
      commit: () {
        if (!_tryReplaceSessionUsage(next)) return false;
        turnBudget.usageStateRetainedBytes = retained;
        return true;
      },
      clear: () {},
      clearOnFailure: false,
    );
    return (usage: accepted ? next : null, invalidResource: null);
  }

  AgentSession? _replaceTurnSessionInfo(Map<String, Object?> metadata) {
    final session = currentSession;
    if (session == null) return null;
    final sessionId = metadata['sessionId'];
    if (sessionId is String &&
        sessionId.isNotEmpty &&
        sessionId != session.id) {
      return null;
    }
    final rawTitle = metadata['title'];
    final title = rawTitle is String ? normalizeSessionTitle(rawTitle) : null;
    final updatedAtRaw = metadata['updatedAt'];
    final updatedAt = updatedAtRaw is String
        ? DateTime.tryParse(updatedAtRaw)?.toLocal()
        : null;
    final updated = session.copyWith(title: title, updatedAt: updatedAt);
    final estimator = acp.ChatRetainedSizeEstimator(budget: inputBudget);
    var retained = _sessionInfoStateHostRetainedBytes;
    if (updated.title != null) {
      retained = projectionAddEstimatedRetainedBytes(
        retained,
        estimator,
        updated.title,
      );
    }
    if (updated.updatedAt != null) {
      retained = projectionAddEstimatedRetainedBytes(
        retained,
        estimator,
        updated.updatedAt!.toIso8601String(),
      );
    }
    final turnBudget = _ensureTurnBudget();
    final previousSession = _currentSession;
    if (!_canAdmitAuxiliaryUiState(
      apply: () => _currentSession = updated,
      rollback: () => _currentSession = previousSession,
    )) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'UI state retained bytes',
        limit: inputBudget.maxUiStateBytes,
        observedAtLeast: inputBudget.maxUiStateBytes + 1,
      );
      return null;
    }
    final accepted = _replaceTurnState(
      turnBudget,
      previousRetained: turnBudget.sessionInfoStateRetainedBytes,
      nextRetained: retained,
      commit: () {
        if (!_tryReplaceCurrentSession(updated)) return false;
        _upsertSession(updated);
        turnBudget.sessionInfoStateRetainedBytes = retained;
        return true;
      },
      clear: () {},
      clearOnFailure: false,
    );
    return accepted ? updated : null;
  }

  void _recordTurnOverflow(
    _TurnBudgetState turnBudget, {
    required String resource,
    required int limit,
    required int observedAtLeast,
  }) {
    turnBudget.overflowed = true;
    final omission = acp.ChatInputOmission(
      reason: acp.ChatInputOmissionReason.inputLimit,
      resource: resource,
      truncated: false,
      limit: limit,
      observedAtLeast: observedAtLeast,
    );
    if (_trackingAgentEvent && !_suppressAgentEventProjection) {
      _eventRootOmission ??= omission;
    }
    if (turnBudget.overflowMarkerPublished) return;
    ChatMessage? target;
    for (var index = messages.length - 1; index >= 0; index -= 1) {
      final candidate = messages[index];
      if (turnBudget.messageRetainedBytes.containsKey(candidate)) {
        target = candidate;
        break;
      }
    }
    if (target != null &&
        target.omissions.length < inputBudget.maxCollectionItems &&
        !target.omissions.any(
          (existing) =>
              existing.resource == omission.resource &&
              existing.reason == omission.reason,
        )) {
      final previousRetained = turnBudget.messageRetainedBytes[target]!;
      final nextRetained = projectionEstimateChatMessageRetainedBytes(
        metadata: target.metadata,
        omissions: <acp.ChatInputOmission>[...target.omissions, omission],
        acceptedUtf8Bytes: target.acceptedUtf8Bytes,
        inputBudget: inputBudget,
      );
      final delta = nextRetained - previousRetained;
      if (delta >= 0 &&
          delta <= turnBudget.maxRetainedBytes - turnBudget.retainedBytes &&
          _canFitActiveMessageRetainedDelta(
            delta,
            allowCompleteTurnEviction: false,
          ) &&
          target.projectionAddOmissionForOwner(_messageOwnerToken, omission)) {
        turnBudget.retainedBytes += delta;
        _activeTimelineRetainedBytes += delta;
        turnBudget.messageRetainedBytes[target] = nextRetained;
        turnBudget.materializationTargets.add(target);
        turnBudget.overflowMarkerPublished = true;
        _enforceTimelineBudget();
        _refreshActiveUiStateBudget();
        return;
      }
    }
    final marker = ChatMessage(
      role: ChatMessageRole.status,
      text: '',
      omissions: <acp.ChatInputOmission>[omission],
      inputBudget: inputBudget,
    );
    final markerRetained = marker.retainedBytes;
    if (turnBudget.items < turnBudget.maxItems &&
        markerRetained <=
            turnBudget.maxRetainedBytes - turnBudget.retainedBytes) {
      final ownedMarker = _appendTimelineMessage(
        marker,
        allowCompleteTurnEviction: false,
      );
      if (ownedMarker == null) {
        return;
      }
      turnBudget.items += 1;
      turnBudget.retainedBytes += markerRetained;
      turnBudget.messageRetainedBytes[ownedMarker] = markerRetained;
      turnBudget.overflowMarkerPublished = true;
    }
  }

  void _appendTextToMessage(ChatMessage target, String chunk) {
    final turnBudget = _ensureTurnBudget();
    _appendBudgetedChunk(
      turnBudget: turnBudget,
      target: target,
      chunk: chunk,
      thought: false,
    );
  }

  void _appendThoughtToMessage(ChatMessage target, String chunk) {
    final turnBudget = _ensureTurnBudget();
    _appendBudgetedChunk(
      turnBudget: turnBudget,
      target: target,
      chunk: chunk,
      thought: true,
    );
  }

  void _appendBudgetedChunk({
    required _TurnBudgetState turnBudget,
    required ChatMessage target,
    required String chunk,
    required bool thought,
  }) {
    final counter = thought ? turnBudget.thought : turnBudget.text;
    if (thought ? turnBudget.thoughtRootDrained : turnBudget.textRootDrained) {
      return;
    }
    if (thought) {
      turnBudget.thoughtCounterTouched = true;
    } else {
      turnBudget.textCounterTouched = true;
    }
    final pending = thought
        ? turnBudget.thoughtPendingHigh
        : turnBudget.textPendingHigh;
    if (thought) {
      turnBudget.thoughtTarget = target;
    } else {
      turnBudget.textTarget = target;
    }

    final accepted = counter.append(chunk);
    final parts = <ChatTextAppend>[];
    if (pending != null &&
        !identical(pending.target, target) &&
        accepted.safePrefix.isNotEmpty) {
      final pairsWithLow =
          chunk.isNotEmpty && _isChatLowSurrogate(chunk.codeUnitAt(0));
      final resolvedCodeUnits = pairsWithLow ? 2 : 1;
      final resolvedBytes = pairsWithLow ? 4 : 3;
      final resolvedPrefix = pairsWithLow
          ? String.fromCharCodes(<int>[pending.codeUnit, chunk.codeUnitAt(0)])
          : String.fromCharCode(pending.codeUnit);
      parts.add(
        ChatTextAppend(
          target: pending.target,
          text: resolvedPrefix,
          acceptedUtf8Bytes: resolvedBytes,
        ),
      );
      parts.add(
        ChatTextAppend(
          target: target,
          text: accepted.safePrefix.substring(resolvedCodeUnits),
          acceptedUtf8Bytes: accepted.acceptedBytes - resolvedBytes,
        ),
      );
    } else {
      parts.add(
        ChatTextAppend(
          target: target,
          text: accepted.safePrefix,
          acceptedUtf8Bytes: accepted.acceptedBytes,
        ),
      );
    }

    final omissionTarget = accepted.omission == null
        ? null
        : pending != null && accepted.safePrefix.isEmpty
        ? pending.target
        : target;
    if (!_applyTurnTextMutation(
      turnBudget,
      parts: parts,
      omissionTarget: omissionTarget,
      omission: accepted.omission,
    )) {
      if (thought) {
        turnBudget.thoughtRootDrained = true;
        turnBudget.thoughtPendingHigh = null;
      } else {
        turnBudget.textRootDrained = true;
        turnBudget.textPendingHigh = null;
      }
      _recordTurnOverflow(
        turnBudget,
        resource: 'turn retained bytes',
        limit: turnBudget.normalRetainedByteLimit,
        observedAtLeast: turnBudget.normalRetainedByteLimit + 1,
      );
      return;
    }

    final _PendingHighSurrogate? nextPending;
    if (accepted.omission != null) {
      nextPending = null;
      if (thought) {
        turnBudget.thoughtRootDrained = true;
      } else {
        turnBudget.textRootDrained = true;
      }
    } else if (chunk.isEmpty) {
      nextPending = pending;
    } else {
      final lastCodeUnit = chunk.codeUnitAt(chunk.length - 1);
      nextPending = _isChatHighSurrogate(lastCodeUnit)
          ? _PendingHighSurrogate(target: target, codeUnit: lastCodeUnit)
          : null;
    }
    if (thought) {
      turnBudget.thoughtPendingHigh = nextPending;
    } else {
      turnBudget.textPendingHigh = nextPending;
    }
  }

  bool _applyTurnTextMutation(
    _TurnBudgetState turnBudget, {
    required List<ChatTextAppend> parts,
    ChatMessage? omissionTarget,
    acp.ChatInputOmission? omission,
  }) {
    try {
      final mutation = ChatTextMutation.prepare(
        parts: parts,
        previousRetained: turnBudget.messageRetainedBytes,
        inputBudget: inputBudget,
        omissionTarget: omissionTarget,
        omission: omission,
      );
      final totalDelta = mutation.totalDelta;
      final nextRetained = mutation.nextRetained;
      if (totalDelta >
          turnBudget.normalRetainedByteLimit - turnBudget.retainedBytes) {
        return false;
      }
      if (!_canFitActiveMessageRetainedDelta(totalDelta)) {
        _recordTurnOverflow(
          turnBudget,
          resource: 'UI state retained bytes',
          limit: inputBudget.maxUiStateBytes,
          observedAtLeast: inputBudget.maxUiStateBytes + 1,
        );
        return false;
      }
      turnBudget.materializationTargets.addAll(
        mutation.apply(_messageOwnerToken),
      );
      turnBudget.retainedBytes += totalDelta;
      _activeTimelineRetainedBytes += totalDelta;
      for (final entry in nextRetained.entries) {
        turnBudget.messageRetainedBytes[entry.key] = entry.value;
      }
      _enforceTimelineBudget();
      _refreshActiveUiStateBudget();
      if (_trackingAgentEvent) {
        for (final part in parts) {
          _markAgentEventAccepted(text: part.text);
        }
        if (!_suppressAgentEventProjection) {
          _eventAcceptedTextOmission ??= omission;
        }
      }
      return true;
    } on Object {
      return false;
    }
  }

  void _finishTurnBudget() {
    _streamingNotificationPending = false;
    final turnBudget = _turnBudget;
    if (turnBudget == null) {
      _activeTurnId = null;
      return;
    }
    _turnBudget = null;
    final textFinishTarget =
        turnBudget.textPendingHigh?.target ?? turnBudget.textTarget;
    final thoughtFinishTarget =
        turnBudget.thoughtPendingHigh?.target ?? turnBudget.thoughtTarget;
    _appendFinishedText(turnBudget, textFinishTarget, turnBudget.text.finish());
    _appendFinishedText(
      turnBudget,
      thoughtFinishTarget,
      turnBudget.thought.finish(),
    );
    turnBudget.textPendingHigh = null;
    turnBudget.thoughtPendingHigh = null;
    _materializeBudgetTargets(turnBudget);
    _activeTurnId = null;
    _enforceTimelineBudget();
    _refreshActiveUiStateBudget();
  }

  void _appendFinishedText(
    _TurnBudgetState turnBudget,
    ChatMessage? target,
    acp.ChatTextBudgetChunk finished,
  ) {
    if (target == null) return;
    final applied = _applyTurnTextMutation(
      turnBudget,
      parts: <ChatTextAppend>[
        ChatTextAppend(
          target: target,
          text: finished.safePrefix,
          acceptedUtf8Bytes: finished.acceptedBytes,
        ),
      ],
      omissionTarget: finished.omission == null ? null : target,
      omission: finished.omission,
    );
    if (!applied) {
      _recordTurnOverflow(
        turnBudget,
        resource: 'turn retained bytes',
        limit: turnBudget.normalRetainedByteLimit,
        observedAtLeast: turnBudget.normalRetainedByteLimit + 1,
      );
    }
  }
}
