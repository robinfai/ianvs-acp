part of 'chat_controller.dart';

extension _PermissionHistory on ChatController {
  void _recordPermissionRequest(ChatPermissionRequest request) {
    final entry = ChatPermissionAuditEntry(
      request: _permissionRequestForAudit(request),
      status: ChatPermissionAuditStatus.pending,
      recordedAt: request.requestedAt,
    );
    _permissionHistory.insert(0, entry);
    final encodedBytes = chatPermissionAuditEntryEncodedBytes(entry);
    _permissionHistoryEntryEncodedBytes.insert(0, encodedBytes);
    _permissionHistoryEncodedBytes += encodedBytes;
    _trimPermissionHistory();
    _permissionHistoryRevision += 1;
  }

  ChatPermissionRequest _permissionRequestForAudit(
    ChatPermissionRequest request,
  ) {
    return request.forAudit(
      metadata: redactedPermissionMetadataForAudit(request),
      title: redactedPermissionTitleForAudit(request),
      rationale: redactedPermissionRationaleForAudit(request),
    );
  }

  void _trimPermissionHistory() {
    while (_permissionHistory.length > permissionHistoryLimit ||
        _permissionHistoryEncodedBytes > permissionHistoryEncodedByteLimit) {
      final evicted = _permissionHistory.removeLast();
      final sessionId = evicted.request.sessionId.trim();
      if (sessionId.isNotEmpty) {
        _permissionHistoryOverflowExemptSessionIds.remove(sessionId);
        _permissionHistoryTruncatedSessionIds.remove(sessionId);
        _permissionHistoryTruncatedSessionIds.add(sessionId);
      }
      _permissionHistoryEncodedBytes -= _permissionHistoryEntryEncodedBytes
          .removeLast();
    }
    final retainedSessionIds = _permissionHistory
        .map((entry) => entry.request.sessionId.trim())
        .where((sessionId) => sessionId.isNotEmpty)
        .toSet();
    final protectedSessionIds = <String>{...retainedSessionIds};
    final activeSessionId = currentSession?.id.trim();
    if (activeSessionId != null && activeSessionId.isNotEmpty) {
      protectedSessionIds.add(activeSessionId);
    }
    protectedSessionIds.addAll(
      sessions
          .map((session) => session.id.trim())
          .where((sessionId) => sessionId.isNotEmpty),
    );
    protectedSessionIds.addAll(
      _sessionViewSnapshots.values
          .map((snapshot) => snapshot.session.id.trim())
          .where((sessionId) => sessionId.isNotEmpty),
    );
    final excessMarkerIds =
        _permissionHistoryTruncatedSessionIds.length - permissionHistoryLimit;
    if (excessMarkerIds > 0 && !_permissionHistoryProvenanceOverflow) {
      _permissionHistoryProvenanceOverflow = true;
      for (final sessionId in protectedSessionIds) {
        if (!_permissionHistoryTruncatedSessionIds.contains(sessionId)) {
          _rememberPermissionHistoryOverflowExemption(sessionId);
        }
      }
    }
    final evictedMarkerIds = _permissionHistoryTruncatedSessionIds
        .take(excessMarkerIds < 0 ? 0 : excessMarkerIds)
        .toList(growable: false);
    for (final sessionId in evictedMarkerIds) {
      _permissionHistoryTruncatedSessionIds.remove(sessionId);
      _permissionHistoryOverflowExemptSessionIds.remove(sessionId);
    }
  }

  void _markPermissionHistoryCompleteForSession(String sessionId) {
    final normalizedSessionId = sessionId.trim();
    if (normalizedSessionId.isEmpty) return;
    _permissionHistoryTruncatedSessionIds.remove(normalizedSessionId);
    if (_permissionHistoryProvenanceOverflow) {
      _rememberPermissionHistoryOverflowExemption(normalizedSessionId);
    }
  }

  void _rememberPermissionHistoryOverflowExemption(String sessionId) {
    _permissionHistoryOverflowExemptSessionIds.remove(sessionId);
    _permissionHistoryOverflowExemptSessionIds.add(sessionId);
    while (_permissionHistoryOverflowExemptSessionIds.length >
        permissionHistoryLimit) {
      _permissionHistoryOverflowExemptSessionIds.remove(
        _permissionHistoryOverflowExemptSessionIds.first,
      );
    }
  }

  void _removePermissionHistoryForSession(String sessionId) {
    final normalizedSessionId = sessionId.trim();
    if (normalizedSessionId.isEmpty) return;
    var changed = false;
    for (var index = _permissionHistory.length - 1; index >= 0; index -= 1) {
      if (_permissionHistory[index].request.sessionId.trim() !=
          normalizedSessionId) {
        continue;
      }
      _permissionHistory.removeAt(index);
      _permissionHistoryEncodedBytes -= _permissionHistoryEntryEncodedBytes
          .removeAt(index);
      changed = true;
    }
    changed =
        _permissionHistoryTruncatedSessionIds.remove(normalizedSessionId) ||
        changed;
    if (_permissionHistoryProvenanceOverflow) {
      _rememberPermissionHistoryOverflowExemption(normalizedSessionId);
    }
    if (changed) _permissionHistoryRevision += 1;
  }

  void _clearPermissionHistory() {
    if (_permissionHistory.isEmpty &&
        _permissionHistoryTruncatedSessionIds.isEmpty &&
        !_permissionHistoryProvenanceOverflow) {
      return;
    }
    _permissionHistory.clear();
    _permissionHistoryEntryEncodedBytes.clear();
    _permissionHistoryEncodedBytes = 0;
    _permissionHistoryTruncatedSessionIds.clear();
    _permissionHistoryProvenanceOverflow = false;
    _permissionHistoryOverflowExemptSessionIds.clear();
    _permissionHistoryRevision += 1;
  }

  void _replacePermissionHistoryEntry(
    int index,
    ChatPermissionAuditEntry replacement,
  ) {
    final replacementBytes = chatPermissionAuditEntryEncodedBytes(replacement);
    final previousBytes = _permissionHistoryEntryEncodedBytes[index];
    _permissionHistory[index] = replacement;
    _permissionHistoryEntryEncodedBytes[index] = replacementBytes;
    _permissionHistoryEncodedBytes += replacementBytes - previousBytes;
    _trimPermissionHistory();
    _permissionHistoryRevision += 1;
  }

  void _recordPermissionDecision(
    ChatPermissionRequest request,
    ChatPermissionDecision decision, {
    ChatPermissionDecisionSource source = ChatPermissionDecisionSource.manual,
    ChatPermissionReviewResult? reviewResult,
    String? selectedOptionId,
  }) {
    final index = _permissionHistory.indexWhere(
      (entry) => entry.request.bindingKey == request.bindingKey,
    );
    if (index == -1) return;
    final recordedRequest = _permissionHistory[index].request;
    final status = _permissionAuditStatus(decision);
    final boundedReviewResult = reviewResult == null
        ? null
        : sanitizeChatPermissionReviewResult(
            reviewResult,
            inputBudget: inputBudget,
            maxEncodedBytes: permissionReviewResultEncodedByteLimit,
          );
    _replacePermissionHistoryEntry(
      index,
      _permissionHistory[index].copyWith(
        status: _permissionAuditStatus(decision),
        resolvedAt: DateTime.now(),
        decisionSource: source,
        reviewResult: boundedReviewResult,
        selectedOptionId: selectedOptionId,
      ),
    );
    _notifyPermissionEventObservers(
      ChatPermissionEvent.resolved(
        recordedRequest,
        decision: decision,
        decisionSource: source,
        status: status,
      ),
    );
  }

  void _recordPermissionReview(
    ChatPermissionRequest request,
    ChatPermissionReviewResult reviewResult,
  ) {
    final index = _permissionHistory.indexWhere(
      (entry) => entry.request.bindingKey == request.bindingKey,
    );
    if (index == -1) return;
    final boundedReviewResult = sanitizeChatPermissionReviewResult(
      reviewResult,
      inputBudget: inputBudget,
      maxEncodedBytes: permissionReviewResultEncodedByteLimit,
    );
    _replacePermissionHistoryEntry(
      index,
      _permissionHistory[index].copyWith(reviewResult: boundedReviewResult),
    );
  }

  ChatPermissionAuditStatus _permissionAuditStatus(
    ChatPermissionDecision decision,
  ) {
    return switch (decision) {
      ChatPermissionDecision.allow => ChatPermissionAuditStatus.allowed,
      ChatPermissionDecision.deny => ChatPermissionAuditStatus.denied,
      ChatPermissionDecision.cancel => ChatPermissionAuditStatus.cancelled,
    };
  }
}
