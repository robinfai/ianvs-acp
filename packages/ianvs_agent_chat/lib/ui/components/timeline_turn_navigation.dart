part of 'chat_timeline.dart';

class _TimelineEntry {
  _TimelineEntry.message(this.message) : activityMessages = null;

  _TimelineEntry.toolGroup(this.activityMessages) : message = null;

  final ChatMessageView? message;
  final List<ChatMessageView>? activityMessages;

  String? get toolGroupIdentity {
    final activity = activityMessages;
    if (activity == null) return null;
    for (final message in activity) {
      if (message.role != ChatMessageRole.tool) continue;
      final callId = _toolCallIdMetadata(message.metadata);
      if (callId != null) return callId;
      return 'anonymous-${identityHashCode(message)}';
    }
    return null;
  }
}

class _TurnOutlineEntry {
  const _TurnOutlineEntry({
    required this.turnIndex,
    required this.promptPreview,
    required this.responsePreview,
  });

  final int turnIndex;
  final String promptPreview;
  final String responsePreview;
}

class _TimelineTurn {
  const _TimelineTurn({required this.turnId, required this.messages});

  final int? turnId;
  final List<ChatMessageView> messages;

  ChatMessageView? get summary {
    for (final message in messages.reversed) {
      if (message.metadata['kind'] == 'assistant_summary') return message;
    }
    return null;
  }

  ChatMessageView? get finalResponse {
    final explicitSummary = summary;
    if (explicitSummary != null) return explicitSummary;
    for (var index = messages.length - 1; index >= 0; index--) {
      final message = messages[index];
      if (message.role == ChatMessageRole.assistant &&
          message.text.trim().isNotEmpty) {
        final followedByExecution = messages
            .skip(index + 1)
            .any(_isExecutionAfterAssistant);
        if (followedByExecution) continue;
        return message;
      }
    }
    return null;
  }

  List<ChatMessageView> get userMessages => messages
      .where(
        (message) =>
            message.role == ChatMessageRole.user &&
            !_isPureAttachmentProjection(message),
      )
      .toList(growable: false);

  List<ChatMessageView> get resultMessages =>
      messages.where(_isPersistentTurnResult).toList(growable: false);

  List<ChatMessageView> get processMessages {
    final response = finalResponse;
    final results = resultMessages;
    return messages
        .where(
          (message) =>
              message.role != ChatMessageRole.user &&
              !identical(message, response) &&
              !results.any((result) => identical(result, message)),
        )
        .toList(growable: false);
  }

  bool get isComplete {
    if (summary != null) return true;
    return messages.any(
      (message) =>
          message.role == ChatMessageRole.status &&
          _stringMetadata(message.metadata, 'kind') == 'turn',
    );
  }

  String get elapsedLabel {
    if (messages.length < 2) return 'Processed';
    final first = _messageTimestamp(messages.first);
    final last = _messageTimestamp(messages.last);
    if (first == null || last == null) return 'Processed';
    final elapsed = last.difference(first);
    if (elapsed.isNegative) return 'Processed';
    if (elapsed.inSeconds == 0) return 'Processed';
    if (elapsed.inMinutes > 0) {
      return 'Processed ${elapsed.inMinutes}m ${elapsed.inSeconds % 60}s';
    }
    return 'Processed ${elapsed.inSeconds}s';
  }

  String get responsePreview {
    final response = finalResponse?.text.trim();
    if (response != null && response.isNotEmpty) {
      return response;
    }
    return 'Execution in progress';
  }
}

bool _isExecutionAfterAssistant(ChatMessageView message) {
  if (message.role == ChatMessageRole.tool) return true;
  if (message.role != ChatMessageRole.status) return false;
  final kind = _stringMetadata(message.metadata, 'kind');
  return kind != 'turn' && kind != 'diff' && kind != 'assistant_summary';
}

bool _isPureAttachmentProjection(ChatMessageView message) {
  return _lazyMapCount(message.metadata['contentBlocks']) == 0 &&
      isAttachmentProjectionText(message.text);
}

bool _isPersistentTurnResult(ChatMessageView message) {
  if (message.role == ChatMessageRole.status) {
    return _stringMetadata(message.metadata, 'kind') == 'diff';
  }
  if (message.role != ChatMessageRole.tool) return false;
  final parsed = ToolPresentationSource.fromMessage(message);
  return _toolDiffs(parsed.content).isNotEmpty;
}

int? _messageTurnId(ChatMessageView message) {
  try {
    return message.turnId;
  } on NoSuchMethodError {
    return null;
  }
}

DateTime? _messageTimestamp(ChatMessageView message) {
  try {
    return message.timestamp;
  } on NoSuchMethodError {
    return null;
  }
}

class _TurnSectionBubble extends StatefulWidget {
  const _TurnSectionBubble({
    super.key,
    required this.turn,
    required this.agentName,
    required this.inferredComplete,
    required this.inputBudget,
    required this.onTapLink,
  });

  final _TimelineTurn turn;
  final String agentName;
  final bool inferredComplete;
  final ChatInputBudget inputBudget;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  State<_TurnSectionBubble> createState() => _TurnSectionBubbleState();
}

class _TurnSectionBubbleState extends State<_TurnSectionBubble> {
  late bool _expanded = _initiallyExpanded();
  final Map<String, bool> _expandedToolGroups = <String, bool>{};

  bool get _isComplete => widget.turn.isComplete || widget.inferredComplete;

  bool _initiallyExpanded() {
    return !_isComplete ||
        widget.turn.finalResponse == null ||
        widget.turn.processMessages.isEmpty;
  }

  @override
  void didUpdateWidget(covariant _TurnSectionBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasComplete = oldWidget.turn.isComplete || oldWidget.inferredComplete;
    if (!wasComplete && _isComplete) {
      _expanded = _expandedToolGroups.values.any((expanded) => expanded)
          ? true
          : _initiallyExpanded();
    }
  }

  @override
  Widget build(BuildContext context) {
    final response = widget.turn.finalResponse;
    final userEntries = _timelineEntries(widget.turn.userMessages);
    final processEntries = _timelineEntries(widget.turn.processMessages);
    final resultEntries = _timelineEntries(widget.turn.resultMessages);
    final hasCollapsibleProcess =
        _isComplete && response != null && processEntries.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < userEntries.length; index++) ...[
          _buildEntry(userEntries[index]),
          if (index != userEntries.length - 1) SizedBox(height: 8),
        ],
        if (userEntries.isNotEmpty &&
            (hasCollapsibleProcess || response != null))
          SizedBox(height: 32),
        if (hasCollapsibleProcess)
          _ProcessedTurnHeader(
            label: widget.turn.elapsedLabel,
            expanded: _expanded,
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
        if (hasCollapsibleProcess) SizedBox(height: 12),
        if (_expanded || !hasCollapsibleProcess)
          for (var index = 0; index < processEntries.length; index++) ...[
            _buildEntry(processEntries[index]),
            if (index != processEntries.length - 1) SizedBox(height: 10),
          ],
        if ((_expanded || !hasCollapsibleProcess) &&
            processEntries.isNotEmpty &&
            response != null)
          SizedBox(height: 14),
        if (response != null) _buildEntry(_TimelineEntry.message(response)),
        if (response != null && resultEntries.isNotEmpty) SizedBox(height: 16),
        for (var index = 0; index < resultEntries.length; index++) ...[
          _buildEntry(resultEntries[index]),
          if (index != resultEntries.length - 1) SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildEntry(_TimelineEntry entry) {
    if (entry.activityMessages != null) {
      final identity = entry.toolGroupIdentity!;
      return _ToolGroupBubble(
        messages: entry.activityMessages!,
        inputBudget: widget.inputBudget,
        expanded: _expandedToolGroups[identity] ?? false,
        onExpansionChanged: (expanded) {
          setState(() => _expandedToolGroups[identity] = expanded);
        },
      );
    }
    return _MessageBubble(
      message: entry.message!,
      agentName: widget.agentName,
      inputBudget: widget.inputBudget,
      onTapLink: widget.onTapLink,
    );
  }
}

class _TurnNavigationRail extends StatefulWidget {
  const _TurnNavigationRail({
    required this.entries,
    required this.activeIndex,
    required this.hoveredIndex,
    required this.onHover,
    required this.onTap,
  });

  final List<_TurnOutlineEntry> entries;
  final int activeIndex;
  final int? hoveredIndex;
  final void Function(int? index, double? markerGlobalY) onHover;
  final ValueChanged<int> onTap;

  @override
  State<_TurnNavigationRail> createState() => _TurnNavigationRailState();
}

class _TurnNavigationRailState extends State<_TurnNavigationRail> {
  final ScrollController _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    _scheduleActiveMarkerVisibility();
  }

  @override
  void didUpdateWidget(covariant _TurnNavigationRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex ||
        oldWidget.entries.length != widget.entries.length) {
      _scheduleActiveMarkerVisibility();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _scheduleActiveMarkerVisibility() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients || widget.entries.isEmpty) {
        return;
      }
      final position = _controller.position;
      final activeIndex = widget.activeIndex.clamp(
        0,
        widget.entries.length - 1,
      );
      final centeredPadding =
          (position.viewportDimension -
                  widget.entries.length * _turnNavigationMarkerPitch)
              .clamp(0.0, double.infinity) /
          2;
      final markerCenter =
          centeredPadding +
          activeIndex * _turnNavigationMarkerPitch +
          _turnNavigationMarkerPitch / 2;
      final target = markerCenter - position.viewportDimension / 2;
      final clampedTarget = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((position.pixels - clampedTarget).abs() < 0.5) return;
      unawaited(
        _controller.animateTo(
          clampedTarget,
          duration: Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: 'Conversation turn navigation',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final contentExtent =
              widget.entries.length * _turnNavigationMarkerPitch;
          final centeredPadding = constraints.maxHeight.isFinite
              ? ((constraints.maxHeight - contentExtent) / 2).clamp(
                  0.0,
                  double.infinity,
                )
              : 0.0;
          return MouseRegion(
            onExit: (_) => widget.onHover(null, null),
            child: ListView.builder(
              key: ValueKey('turn-navigation-outline-list'),
              controller: _controller,
              padding: EdgeInsets.symmetric(vertical: centeredPadding),
              physics: ClampingScrollPhysics(),
              itemExtent: _turnNavigationMarkerPitch,
              itemCount: widget.entries.length,
              itemBuilder: (context, index) {
                final entry = widget.entries[index];
                final hoverInfluence = _hoverInfluence(index);
                final isActive = index == widget.activeIndex;
                final baseColor = isActive
                    ? ChatTheme.of(context).textPrimary
                    : ChatTheme.of(context).border;
                return Semantics(
                  button: true,
                  label:
                      'Go to user message ${index + 1}: ${entry.promptPreview}',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    onEnter: (event) =>
                        widget.onHover(index, event.position.dy),
                    child: GestureDetector(
                      key: ValueKey('turn-navigation-marker-$index'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onTap(index),
                      child: SizedBox(
                        width: _turnNavigationMarkerWidth,
                        height: _turnNavigationMarkerExtent,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: AnimatedContainer(
                            key: ValueKey('turn-navigation-bar-$index'),
                            duration: Duration(milliseconds: 220),
                            curve: Curves.easeOutQuart,
                            width:
                                _turnNavigationIdleBarWidth +
                                (_turnNavigationHoverBarWidth -
                                        _turnNavigationIdleBarWidth) *
                                    hoverInfluence,
                            height: isActive || hoverInfluence > 0.65 ? 3 : 2,
                            decoration: BoxDecoration(
                              color: Color.lerp(
                                baseColor,
                                ChatTheme.of(context).textSecondary,
                                hoverInfluence,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  double _hoverInfluence(int index) {
    final hoveredIndex = widget.hoveredIndex;
    if (hoveredIndex == null) return 0;
    return switch ((index - hoveredIndex).abs()) {
      0 => 1,
      1 => 0.58,
      2 => 0.3,
      3 => 0.12,
      _ => 0,
    };
  }
}

class _TurnNavigationPreview extends StatelessWidget {
  const _TurnNavigationPreview({super.key, required this.entry});

  final _TurnOutlineEntry entry;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('turn-navigation-preview'),
      padding: EdgeInsets.fromLTRB(16, 14, 16, 15),
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surface,
        borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
        border: Border.all(color: ChatTheme.of(context).border),
        boxShadow: kElevationToShadow[4]!,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            entry.promptPreview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ChatTheme.of(context).textPrimary,
              fontSize: 13.5,
              height: 1.4,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: 7),
          Text(
            entry.responsePreview,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ChatTheme.of(context).textSecondary,
              fontSize: 12.5,
              height: 1.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProcessedTurnHeader extends StatelessWidget {
  const _ProcessedTurnHeader({
    required this.label,
    required this.expanded,
    required this.onPressed,
  });

  final String label;
  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      key: ValueKey('processed-turn-toggle'),
      button: true,
      expanded: expanded,
      label: expanded ? 'Collapse processed turn' : 'Expand processed turn',
      child: InkWell(
        borderRadius: BorderRadius.circular(context.ianvs.controlRadius),
        onTap: onPressed,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              Text(
                label,
                style: TextStyle(
                  color: ChatTheme.of(context).textSecondary,
                  fontSize: 13,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                ),
              ),
              SizedBox(width: 4),
              AnimatedRotation(
                turns: expanded ? 0.25 : 0,
                duration: Duration(milliseconds: 160),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: ChatTheme.of(context).textTertiary,
                ),
              ),
              SizedBox(width: 10),
              Expanded(child: Divider(color: ChatTheme.of(context).borderSoft)),
            ],
          ),
        ),
      ),
    );
  }
}
