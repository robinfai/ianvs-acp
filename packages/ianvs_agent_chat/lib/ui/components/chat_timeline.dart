import 'chat_message_frame.dart';
import '../../chat_theme.dart';
import 'dart:async';
import '../../platform/chat_platform.dart';

import 'package:ianvs_design/ianvs_design.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:ianvs_markdown/ianvs_markdown.dart' as markdown;

import 'package:ianvs_agent_core/models/chat_input_budget.dart';
import 'package:ianvs_agent_core/models/chat_message.dart';
import '../bounded_metadata_preview.dart';
import '../image_decode_budget.dart';
import '../user_message_projection.dart';
import '../markdown_render_budget.dart';
import '../tool_presentation/tool_presentation_registry.dart';
import 'bounded_image_preview.dart';
import 'markdown_code_block.dart';
import 'scroll_fade_region.dart';

part 'timeline_turn_navigation.dart';
part 'timeline_tool_cards.dart';
part 'timeline_content_blocks.dart';
part 'timeline_status_cards.dart';

const List<String> _toolCallIdMetadataKeys = [
  'toolCallId',
  'tool_call_id',
  'id',
  'callId',
  'call_id',
];

const int _maxTimelineSignatureMessages = 200;
const int _inlineCollectionPreviewItems = 5;
const int _contentBlockProjectionBatchItems = 16;
const int _contentBlockVisiblePageItems = 3;
const double _contentBlocksMaxHeight = 320;
const double _nestedDetailsMaxHeight = 280;
const double _commandDetailsMaxHeight = 320;
const double _toolMetadataDetailMaxHeight = 260;
const double _turnNavigationMarkerExtent = 14;
const double _turnNavigationMarkerPitch = 16;
const double _turnNavigationMarkerWidth = 38;
const double _turnNavigationIdleBarWidth = 7;
const double _turnNavigationHoverBarWidth = 34;

class ChatTimeline extends StatefulWidget {
  const ChatTimeline({
    super.key,
    required this.messages,
    this.agentName = 'Codex',
    this.hasActiveSession = false,
    this.activeSessionLabel,
    this.isLoadingSession = false,
    this.messageListRevision = 0,
    this.showNewSessionAction = false,
    this.onNewSession,
    this.onTapLink,
    this.inputBudget = const ChatInputBudget(),
    this.imageDecodeLedger,
    this.boundedImageDecoder = const DartUiBoundedImageDecoder(),
    this.toolPresentationRegistry,
  });

  final List<ChatMessageView> messages;
  final String agentName;
  final bool hasActiveSession;
  final String? activeSessionLabel;
  final bool isLoadingSession;
  final int messageListRevision;
  final bool showNewSessionAction;
  final VoidCallback? onNewSession;
  final MarkdownTapLinkCallback? onTapLink;
  final ChatInputBudget inputBudget;
  final ChatImageDecodeBudgetLedger? imageDecodeLedger;
  final BoundedImageDecoder boundedImageDecoder;
  final ToolPresentationRegistry? toolPresentationRegistry;

  @override
  State<ChatTimeline> createState() => _ChatTimelineState();
}

class _ChatTimelineState extends State<ChatTimeline> {
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _turnItemKeys = <String, GlobalKey>{};
  final GlobalKey _timelineViewportKey = GlobalKey();
  final GlobalKey _timelineCenterSliverKey = GlobalKey();
  late ChatImageDecodeBudgetLedger _imageDecodeLedger;
  int _activeTurnIndex = 0;
  int? _lockedTurnIndex;
  bool _followingLatest = true;
  bool _userScrolling = false;
  int _viewportAnchorTurnIndex = 0;
  int? _hoveredOutlineIndex;
  double? _hoveredMarkerGlobalY;
  late int _messageSignature = _timelineMessagesSignature(
    widget.messages,
    messageListRevision: widget.messageListRevision,
    isLoadingSession: widget.isLoadingSession,
  );

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncActiveTurnFromScroll);
    widget.inputBudget.validate();
    _imageDecodeLedger =
        widget.imageDecodeLedger ??
        ChatImageDecodeBudgetLedger(budget: widget.inputBudget);
    if (widget.messages.isNotEmpty) {
      _scheduleScrollToBottom();
    }
  }

  @override
  void didUpdateWidget(covariant ChatTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.inputBudget.validate();
    if (!identical(widget.imageDecodeLedger, oldWidget.imageDecodeLedger) ||
        (!identical(widget.inputBudget, oldWidget.inputBudget) &&
            widget.imageDecodeLedger == null)) {
      _imageDecodeLedger =
          widget.imageDecodeLedger ??
          ChatImageDecodeBudgetLedger(budget: widget.inputBudget);
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_syncActiveTurnFromScroll);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _syncMessageSignature();

    if (widget.messages.isEmpty) {
      return ColoredBox(
        color: ChatTheme.of(context).surface,
        child: Center(
          child: _EmptyTimeline(
            agentName: widget.agentName,
            hasActiveSession: widget.hasActiveSession,
            activeSessionLabel: widget.activeSessionLabel,
            isLoadingSession: widget.isLoadingSession,
            showNewSessionAction: widget.showNewSessionAction,
            onNewSession: widget.onNewSession,
          ),
        ),
      );
    }

    final turns = _timelineTurns(widget.messages);
    final outlineEntries = _turnOutlineEntries(turns);
    final loadingFooterCount = widget.isLoadingSession ? 1 : 0;

    return ToolPresentationScope(
      registry:
          widget.toolPresentationRegistry ?? ToolPresentationRegistry.defaults,
      child: _ImageDecodeScope(
        ledger: _imageDecodeLedger,
        decoder: widget.boundedImageDecoder,
        inputBudget: widget.inputBudget,
        child: ColoredBox(
          color: ChatTheme.of(context).surface,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final showNavigator =
                  outlineEntries.length > 1 && constraints.maxWidth >= 700;
              final margin = constraints.maxWidth < 600 ? 12.0 : 32.0;
              final viewportAnchorTurnIndex = _viewportAnchorTurnIndex.clamp(
                0,
                turns.length - 1,
              );
              final activeOutlineIndex = _outlineIndexForTurn(
                outlineEntries,
                _activeTurnIndex.clamp(0, turns.length - 1),
              );
              final hoveredOutlineIndex = _hoveredOutlineIndex;
              final hasHoveredOutline =
                  hoveredOutlineIndex != null &&
                  hoveredOutlineIndex >= 0 &&
                  hoveredOutlineIndex < outlineEntries.length;
              return Stack(
                key: _timelineViewportKey,
                children: [
                  NotificationListener<ScrollNotification>(
                    onNotification: _handleTimelineScrollNotification,
                    child: CustomScrollView(
                      key: ValueKey('chat-timeline-list'),
                      controller: _scrollController,
                      center: _timelineCenterSliverKey,
                      anchor: 0.08,
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            showNavigator ? 66 : margin,
                            28,
                            margin,
                            0,
                          ),
                          sliver: SliverList.builder(
                            itemCount: viewportAnchorTurnIndex,
                            itemBuilder: (context, index) {
                              final turnIndex =
                                  viewportAnchorTurnIndex - index - 1;
                              return _buildTimelineTurn(turns, turnIndex);
                            },
                          ),
                        ),
                        SliverPadding(
                          key: _timelineCenterSliverKey,
                          padding: EdgeInsets.fromLTRB(
                            showNavigator ? 66 : margin,
                            0,
                            margin,
                            28,
                          ),
                          sliver: SliverList.builder(
                            itemCount:
                                turns.length -
                                viewportAnchorTurnIndex +
                                loadingFooterCount,
                            itemBuilder: (context, index) {
                              final turnIndex = viewportAnchorTurnIndex + index;
                              if (turnIndex >= turns.length) {
                                return _SessionLoadingFooter();
                              }
                              return _buildTimelineTurn(turns, turnIndex);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showNavigator)
                    Positioned(
                      left: 16,
                      top: 20,
                      bottom: 22,
                      width: _turnNavigationMarkerWidth,
                      child: _TurnNavigationRail(
                        entries: outlineEntries,
                        activeIndex: activeOutlineIndex,
                        hoveredIndex: _hoveredOutlineIndex,
                        onHover: (index, globalY) {
                          if (_hoveredOutlineIndex == index &&
                              _hoveredMarkerGlobalY == globalY) {
                            return;
                          }
                          setState(() {
                            _hoveredOutlineIndex = index;
                            _hoveredMarkerGlobalY = globalY;
                          });
                        },
                        onTap: (index) => _selectOutlineTurn(
                          outlineEntries[index].turnIndex,
                          turns,
                        ),
                      ),
                    ),
                  if (!_followingLatest || _lockedTurnIndex != null)
                    Positioned(
                      right: 16,
                      bottom: 12,
                      child: FilledButton.tonalIcon(
                        key: const Key('chat-jump-to-latest'),
                        onPressed: () {
                          setState(() {
                            _followingLatest = true;
                            _lockedTurnIndex = null;
                          });
                          _scheduleScrollToBottom();
                        },
                        icon: const Icon(Icons.arrow_downward, size: 16),
                        label: const Text('Jump to latest'),
                      ),
                    ),
                  if (showNavigator)
                    AnimatedPositioned(
                      duration: Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      left: 62,
                      top: hasHoveredOutline
                          ? _turnPreviewTop(
                              markerGlobalY: _hoveredMarkerGlobalY,
                              viewportHeight: constraints.maxHeight,
                            )
                          : 12,
                      width: 360,
                      child: IgnorePointer(
                        child: AnimatedSwitcher(
                          duration: Duration(milliseconds: 180),
                          reverseDuration: Duration(milliseconds: 120),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) {
                            final offset = Tween<Offset>(
                              begin: Offset(-0.025, 0),
                              end: Offset.zero,
                            ).animate(animation);
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: offset,
                                child: child,
                              ),
                            );
                          },
                          child: hasHoveredOutline
                              ? _TurnNavigationPreview(
                                  key: ValueKey(
                                    'turn-navigation-preview-$hoveredOutlineIndex',
                                  ),
                                  entry: outlineEntries[hoveredOutlineIndex],
                                )
                              : SizedBox.shrink(
                                  key: ValueKey(
                                    'turn-navigation-preview-empty',
                                  ),
                                ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  GlobalKey _turnItemKey(_TimelineTurn turn, int index) {
    final identity = _turnItemIdentity(turn, index);
    return _turnItemKeys.putIfAbsent(identity, GlobalKey.new);
  }

  String _turnItemIdentity(_TimelineTurn turn, int index) =>
      '${turn.turnId ?? 'turn'}-$index';

  Widget _buildTimelineTurn(List<_TimelineTurn> turns, int index) {
    final turn = turns[index];
    return Padding(
      padding: EdgeInsets.only(bottom: 28),
      child: KeyedSubtree(
        key: _turnItemKey(turn, index),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: ChatTheme.of(context).contentMaxWidth,
            ),
            child: _TurnSectionBubble(
              key: ValueKey('timeline-turn-${turn.turnId}-$index'),
              turn: turn,
              agentName: widget.agentName,
              inferredComplete:
                  index < turns.length - 1 && turn.userMessages.isNotEmpty,
              inputBudget: widget.inputBudget,
              onTapLink: widget.onTapLink,
            ),
          ),
        ),
      ),
    );
  }

  double _turnPreviewTop({
    required double? markerGlobalY,
    required double viewportHeight,
  }) {
    final viewport = _timelineViewportKey.currentContext?.findRenderObject();
    final markerLocalY = viewport is RenderBox && markerGlobalY != null
        ? viewport.globalToLocal(Offset(0, markerGlobalY)).dy
        : 68.0;
    return (markerLocalY - 56).clamp(
      12.0,
      (viewportHeight - 172).clamp(12.0, double.infinity),
    );
  }

  void _syncActiveTurnFromScroll() {
    if (!mounted || !_scrollController.hasClients) return;
    if (_lockedTurnIndex != null) return;
    final turns = _timelineTurns(widget.messages);
    if (turns.length <= 1) return;
    final viewport = _timelineViewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox) return;
    const focusY = 88.0;
    var next = _activeTurnIndex.clamp(0, turns.length - 1);
    var nearestDistance = double.infinity;
    for (var index = 0; index < turns.length; index++) {
      final item = _turnItemKeys[_turnItemIdentity(turns[index], index)]
          ?.currentContext
          ?.findRenderObject();
      if (item is! RenderBox || !item.attached) continue;
      final top = viewport.globalToLocal(item.localToGlobal(Offset.zero)).dy;
      final distance = (top - focusY).abs();
      if (distance < nearestDistance) {
        nearestDistance = distance;
        next = index;
      }
    }
    if (next == _activeTurnIndex) return;
    setState(() => _activeTurnIndex = next);
  }

  bool _handleTimelineScrollNotification(ScrollNotification notification) {
    // Nested code blocks and tool details have their own scroll positions.
    if (notification.depth != 0) return false;
    final directDrag =
        notification is ScrollStartNotification &&
        notification.dragDetails != null;
    final userDirection =
        notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle;
    if (directDrag || userDirection) _userScrolling = true;
    if (notification is ScrollEndNotification) _userScrolling = false;
    if (!_userScrolling) return false;
    var following = _followingLatest;
    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.forward) following = false;
      if (notification.direction == ScrollDirection.reverse &&
          notification.metrics.extentAfter <= 24) {
        following = true;
      }
    }
    if (notification is ScrollUpdateNotification) {
      if ((notification.scrollDelta ?? 0) < 0) following = false;
      if ((notification.scrollDelta ?? 0) > 0 &&
          notification.metrics.extentAfter <= 24) {
        following = true;
      }
    }
    if (_lockedTurnIndex != null || following != _followingLatest) {
      setState(() {
        _lockedTurnIndex = null;
        _followingLatest = following;
      });
    }
    return false;
  }

  void _selectOutlineTurn(int index, List<_TimelineTurn> turns) {
    if (turns.isEmpty) return;
    final targetIndex = index.clamp(0, turns.length - 1);
    if (_lockedTurnIndex == targetIndex) return;
    setState(() {
      _followingLatest = false;
      _viewportAnchorTurnIndex = targetIndex;
      _lockedTurnIndex = targetIndex;
      _activeTurnIndex = targetIndex;
    });
    if (_scrollController.hasClients && _scrollController.offset != 0) {
      _scrollController.jumpTo(0);
    }
  }

  void _syncMessageSignature() {
    final nextSignature = _timelineMessagesSignature(
      widget.messages,
      messageListRevision: widget.messageListRevision,
      isLoadingSession: widget.isLoadingSession,
    );
    if (nextSignature == _messageSignature) return;
    _messageSignature = nextSignature;
    if (widget.messages.isNotEmpty) {
      _scheduleScrollToBottom();
    }
  }

  void _scheduleScrollToBottom({int remainingPasses = 2}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      if (_lockedTurnIndex != null || !_followingLatest) return;
      final position = _scrollController.position;
      if (!position.hasContentDimensions) {
        _scheduleScrollToBottom(remainingPasses: remainingPasses);
        return;
      }
      final bottom = position.maxScrollExtent;
      if (bottom.isFinite && (position.pixels - bottom).abs() > 0.5) {
        _scrollController.jumpTo(bottom);
      }
      final turnCount = _timelineTurns(widget.messages).length;
      final lastTurnIndex = turnCount - 1;
      if (lastTurnIndex >= 0 && _activeTurnIndex != lastTurnIndex) {
        setState(() => _activeTurnIndex = lastTurnIndex);
      }
      if (remainingPasses > 0) {
        _scheduleScrollToBottom(remainingPasses: remainingPasses - 1);
      }
    });
  }
}

class _ImageDecodeScope extends InheritedWidget {
  const _ImageDecodeScope({
    required this.ledger,
    required this.decoder,
    required this.inputBudget,
    required super.child,
  });

  final ChatImageDecodeBudgetLedger ledger;
  final BoundedImageDecoder decoder;
  final ChatInputBudget inputBudget;

  static _ImageDecodeScope of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_ImageDecodeScope>();
    if (scope == null) throw StateError('Missing image decode scope.');
    return scope;
  }

  @override
  bool updateShouldNotify(_ImageDecodeScope oldWidget) =>
      !identical(ledger, oldWidget.ledger) ||
      !identical(decoder, oldWidget.decoder) ||
      !identical(inputBudget, oldWidget.inputBudget);
}

int _timelineMessagesSignature(
  List<ChatMessageView> messages, {
  required int messageListRevision,
  required bool isLoadingSession,
}) {
  final visibleMessages = _signatureTimelineMessages(messages);
  return _messagesSignature(
    visibleMessages,
    messageListRevision: messageListRevision,
    isLoadingSession: isLoadingSession,
  );
}

List<ChatMessageView> _signatureTimelineMessages(
  List<ChatMessageView> messages,
) {
  if (messages.length <= _maxTimelineSignatureMessages) return messages;
  return messages.sublist(messages.length - _maxTimelineSignatureMessages);
}

int _messagesSignature(
  List<ChatMessageView> messages, {
  required int messageListRevision,
  required bool isLoadingSession,
}) {
  return Object.hashAll([
    messageListRevision,
    isLoadingSession,
    for (final message in messages) ...[
      identityHashCode(message),
      message.revision,
    ],
  ]);
}

List<_TimelineTurn> _timelineTurns(List<ChatMessageView> messages) {
  final turns = <_TimelineTurn>[];
  var index = 0;
  while (index < messages.length) {
    final first = messages[index];
    final turnId = _messageTurnId(first);
    if (turnId == null && first.role != ChatMessageRole.user) {
      if (first.role != ChatMessageRole.tool) {
        turns.add(_TimelineTurn(turnId: null, messages: [first]));
        index += 1;
        continue;
      }
      final toolMessages = <ChatMessageView>[];
      while (index < messages.length &&
          _messageTurnId(messages[index]) == null &&
          messages[index].role == ChatMessageRole.tool) {
        toolMessages.add(messages[index]);
        index += 1;
      }
      turns.add(_TimelineTurn(turnId: null, messages: toolMessages));
      continue;
    }
    final turnMessages = <ChatMessageView>[];
    while (index < messages.length) {
      final candidate = messages[index];
      final candidateTurnId = _messageTurnId(candidate);
      if (turnId != null && candidateTurnId != turnId) break;
      if (turnId == null && candidateTurnId != null) break;
      if (turnId == null &&
          turnMessages.isNotEmpty &&
          candidate.role == ChatMessageRole.user) {
        break;
      }
      turnMessages.add(messages[index]);
      index += 1;
    }
    turns.add(_TimelineTurn(turnId: turnId, messages: turnMessages));
  }
  return turns;
}

List<_TurnOutlineEntry> _turnOutlineEntries(List<_TimelineTurn> turns) {
  final entries = <_TurnOutlineEntry>[];
  for (var turnIndex = 0; turnIndex < turns.length; turnIndex++) {
    final turn = turns[turnIndex];
    final prompt = _outlinePromptPreview(turn.userMessages);
    if (prompt == null) continue;
    entries.add(
      _TurnOutlineEntry(
        turnIndex: turnIndex,
        promptPreview: prompt,
        responsePreview: turn.responsePreview,
      ),
    );
  }
  return entries;
}

String? _outlinePromptPreview(List<ChatMessageView> messages) {
  final candidates = messages
      .map((message) => userPromptDisplayText(message.text))
      .where((text) => text.isNotEmpty)
      .toList(growable: false);
  if (candidates.isEmpty) return null;
  for (final text in candidates) {
    if (!isAttachmentProjectionText(text)) return text;
  }
  return null;
}

int _outlineIndexForTurn(List<_TurnOutlineEntry> entries, int activeTurnIndex) {
  var activeIndex = 0;
  for (var index = 0; index < entries.length; index++) {
    if (entries[index].turnIndex > activeTurnIndex) break;
    activeIndex = index;
  }
  return activeIndex;
}

List<_TimelineEntry> _timelineEntries(List<ChatMessageView> messages) {
  final entries = <_TimelineEntry>[];
  var index = 0;

  while (index < messages.length) {
    final message = messages[index];
    if (!_isToolGroupActivityMessage(message)) {
      entries.add(_TimelineEntry.message(message));
      index += 1;
      continue;
    }

    final activity = <ChatMessageView>[];
    while (index < messages.length &&
        _isToolGroupActivityMessage(messages[index])) {
      activity.add(messages[index]);
      index += 1;
    }

    final coalescedActivity = _coalesceToolActivity(activity);
    final coalescedTools = coalescedActivity
        .where((message) => message.role == ChatMessageRole.tool)
        .toList(growable: false);
    if (coalescedTools.isEmpty) {
      entries.addAll(coalescedActivity.map(_TimelineEntry.message));
    } else if (coalescedTools.length == 1 && coalescedActivity.length == 1) {
      entries.addAll(coalescedActivity.map(_TimelineEntry.message));
    } else {
      entries.add(_TimelineEntry.toolGroup(coalescedActivity));
    }
  }

  return entries;
}

bool _isThoughtMessage(ChatMessageView message) =>
    message.role == ChatMessageRole.status &&
    _stringMetadata(message.metadata, 'kind') == 'thought';

bool _isToolGroupThinkingMessage(ChatMessageView message) =>
    _isThoughtMessage(message);

bool _isToolGroupActivityMessage(ChatMessageView message) =>
    message.role == ChatMessageRole.tool ||
    _isToolGroupThinkingMessage(message);

List<ChatMessageView> _coalesceToolActivity(List<ChatMessageView> activity) {
  final coalescedTools = _coalesceToolCallChunks(
    activity
        .where((message) => message.role == ChatMessageRole.tool)
        .toList(growable: false),
  );
  final toolsByCallId = <String, ChatMessageView>{};
  for (final tool in coalescedTools) {
    final callId = _toolCallIdMetadata(tool.metadata);
    if (callId != null) toolsByCallId[callId] = tool;
  }
  final emittedCallIds = <String>{};
  final result = <ChatMessageView>[];
  var anonymousToolIndex = 0;
  for (final message in activity) {
    if (message.role != ChatMessageRole.tool) {
      result.add(message);
      continue;
    }
    final callId = _toolCallIdMetadata(message.metadata);
    if (callId != null) {
      if (emittedCallIds.add(callId)) result.add(toolsByCallId[callId]!);
      continue;
    }
    while (anonymousToolIndex < coalescedTools.length &&
        _toolCallIdMetadata(coalescedTools[anonymousToolIndex].metadata) !=
            null) {
      anonymousToolIndex += 1;
    }
    if (anonymousToolIndex < coalescedTools.length) {
      result.add(coalescedTools[anonymousToolIndex]);
      anonymousToolIndex += 1;
    }
  }
  return result;
}

List<ChatMessageView> _coalesceToolCallChunks(List<ChatMessageView> tools) {
  final coalesced = <ChatMessageView>[];
  final indexByCallId = <String, int>{};

  for (final tool in tools) {
    final callId = _toolCallIdMetadata(tool.metadata);
    if (callId == null) {
      coalesced.add(tool);
      continue;
    }

    final existingIndex = indexByCallId[callId];
    if (existingIndex == null) {
      indexByCallId[callId] = coalesced.length;
      coalesced.add(tool);
      continue;
    }

    final existing = coalesced[existingIndex];
    coalesced[existingIndex] = ChatMessageData(
      role: ChatMessageRole.tool,
      text: tool.text.trim().isEmpty ? existing.text : tool.text,
      timestamp: existing.timestamp,
      metadata: _mergeToolMetadata(existing.metadata, tool.metadata),
    );
  }

  return coalesced;
}

Map<String, Object?> _mergeToolMetadata(
  Map<String, Object?> existing,
  Map<String, Object?> update,
) {
  final merged = Map<String, Object?>.from(existing);
  for (final entry in update.entries) {
    if (entry.value == null) continue;
    merged[entry.key] = entry.value;
  }
  return Map.unmodifiable(merged);
}

class _EmptyTimeline extends StatelessWidget {
  const _EmptyTimeline({
    required this.agentName,
    required this.hasActiveSession,
    this.activeSessionLabel,
    required this.isLoadingSession,
    required this.showNewSessionAction,
    this.onNewSession,
  });

  final String agentName;
  final bool hasActiveSession;
  final String? activeSessionLabel;
  final bool isLoadingSession;
  final bool showNewSessionAction;
  final VoidCallback? onNewSession;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 360;
        return SingleChildScrollView(
          padding: EdgeInsets.all(18),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight > 56
                  ? constraints.maxHeight - 56
                  : 0,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  isLoadingSession
                      ? SizedBox(
                          width: compact ? 34 : 40,
                          height: compact ? 34 : 40,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: ChatTheme.of(context).primary,
                          ),
                        )
                      : _CodeCardIllustration(compact: compact),
                  SizedBox(height: compact ? 12 : 14),
                  Text(
                    isLoadingSession
                        ? 'Loading session'
                        : hasActiveSession
                        ? 'Session ready'
                        : 'Start a session to chat with $agentName',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: ChatTheme.of(context).textPrimary,
                      fontSize: compact ? 17 : 19,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                    ),
                  ),
                  SizedBox(height: compact ? 5 : 6),
                  Text(
                    isLoadingSession
                        ? _loadingSessionSubtitle()
                        : hasActiveSession
                        ? _activeSessionSubtitle()
                        : 'Ask questions, get help with code, and more.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: ChatTheme.of(context).textSecondary,
                      fontSize: compact ? 12 : 13,
                      height: 1.4,
                    ),
                  ),
                  if (!hasActiveSession && showNewSessionAction) ...[
                    SizedBox(height: compact ? 12 : 16),
                    Tooltip(
                      message: onNewSession == null
                          ? 'New session is temporarily unavailable'
                          : 'Start a new session',
                      child: FilledButton.icon(
                        onPressed: onNewSession,
                        icon: Icon(Icons.add_rounded, size: 18),
                        label: Text('New Session'),
                        style: FilledButton.styleFrom(
                          foregroundColor: Theme.of(
                            context,
                          ).colorScheme.onPrimary,
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.primary,
                          disabledForegroundColor: ChatTheme.of(
                            context,
                          ).textTertiary,
                          disabledBackgroundColor: ChatTheme.of(
                            context,
                          ).surfaceMuted,
                          elevation: 0,
                          minimumSize: Size(154, compact ? 36 : 40),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          textStyle: Theme.of(context).textTheme.labelLarge!
                              .copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0,
                              ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _activeSessionSubtitle() {
    final label = activeSessionLabel?.trim();
    final prefix = label == null || label.isEmpty ? '' : '$label loaded. ';
    return '${prefix}No replayed messages were returned; continue below.';
  }

  String _loadingSessionSubtitle() {
    final label = activeSessionLabel?.trim();
    if (label == null || label.isEmpty) {
      return 'Loading conversation history. Large sessions can take a moment.';
    }
    return 'Loading $label. Large sessions can take a moment.';
  }
}

class _SessionLoadingFooter extends StatelessWidget {
  const _SessionLoadingFooter();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: ChatTheme.of(context).primary,
              ),
            ),
            SizedBox(width: 8),
            Text(
              'Loading session history',
              style: TextStyle(
                color: ChatTheme.of(context).textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CodeCardIllustration extends StatelessWidget {
  const _CodeCardIllustration({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: compact ? 40 : 46,
      height: compact ? 40 : 46,
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surfaceRaised,
        borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
        border: Border.all(color: ChatTheme.of(context).border),
      ),
      child: Icon(
        Icons.terminal_rounded,
        color: ChatTheme.of(context).textSecondary,
        size: compact ? 19 : 22,
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.agentName,
    required this.inputBudget,
    required this.onTapLink,
  });

  final ChatMessageView message;
  final String agentName;
  final ChatInputBudget inputBudget;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget build(BuildContext context) {
    if (message.metadata['kind'] == 'assistant_summary') {
      return _AssistantSummaryBubble(
        message: message,
        inputBudget: inputBudget,
        onTapLink: onTapLink,
      );
    }
    if (message.role == ChatMessageRole.tool) {
      return ChatToolCard(message: message, inputBudget: inputBudget);
    }
    if (message.role == ChatMessageRole.status &&
        _stringMetadata(message.metadata, 'kind') != null &&
        _stringMetadata(message.metadata, 'kind') != 'unknown') {
      return _StatusBubble(
        message: message,
        inputBudget: inputBudget,
        previewRevision: message.revision,
      );
    }

    final user = message.role == ChatMessageRole.user;
    final assistant = message.role == ChatMessageRole.assistant;
    final displayText = user
        ? userPromptDisplayText(message.text)
        : message.text;
    final markdownDecision = displayText.isEmpty
        ? null
        : scanMarkdownForRendering(displayText, budget: inputBudget);
    final omissions = _distinctOmissions(
      message.omissions,
      markdownDecision?.omission,
    );

    final hasContentBlocks =
        user && _lazyMapCount(message.metadata['contentBlocks']) > 0;
    final imagePaths = user && !hasContentBlocks
        ? textImagePaths(message.text)
        : <String>[];
    return ChatMessageFrame(
      role: message.role,
      roleLabel: assistant ? agentName : null,
      showRole: !user && !assistant,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasContentBlocks)
            _ContentBlocksPreview(
              message: message,
              inputBudget: inputBudget,
              previewRevision: message.revision,
              beforeText: true,
              compactImages: true,
            ),
          if (imagePaths.isNotEmpty) _TextImageThumbnails(paths: imagePaths),
          if ((hasContentBlocks || imagePaths.isNotEmpty) &&
              markdownDecision != null)
            const SizedBox(height: 8),
          if (markdownDecision != null)
            if (markdownDecision.useMarkdown)
              _SelectableMessageMarkdown(
                data: markdownDecision.text,
                user: user,
                onTapLink: onTapLink,
              )
            else
              SelectableText(
                markdownDecision.text,
                style: markdown.ianvsMarkdownStyleSheet(context).p,
              ),
          for (final omission in omissions)
            _InputOmissionNotice(omission: omission, user: user),
          if (!user)
            _ContentBlocksPreview(
              message: message,
              inputBudget: inputBudget,
              previewRevision: message.revision,
            ),
        ],
      ),
    );
  }
}

class _AssistantSummaryBubble extends StatelessWidget {
  const _AssistantSummaryBubble({
    required this.message,
    required this.inputBudget,
    required this.onTapLink,
  });

  final ChatMessageView message;
  final ChatInputBudget inputBudget;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget build(BuildContext context) {
    final decision = scanMarkdownForRendering(
      message.text,
      budget: inputBudget,
    );
    return Padding(
      key: ValueKey('assistant-turn-summary'),
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (decision.useMarkdown)
            _SelectableMessageMarkdown(
              data: decision.text,
              user: false,
              onTapLink: onTapLink,
            )
          else
            SelectableText(
              decision.text,
              style: markdown.ianvsMarkdownStyleSheet(context).p,
            ),
        ],
      ),
    );
  }
}

class _TextImageThumbnails extends StatelessWidget {
  const _TextImageThumbnails({required this.paths});

  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: ValueKey('text-image-thumbnails'),
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      children: [
        for (final path in paths)
          Semantics(
            label: 'Preview ${path.replaceAll('\\', '/').split('/').last}',
            image: true,
            button: true,
            child: Tooltip(
              message: 'Preview image',
              child: InkWell(
                key: ValueKey('text-image-thumbnail:$path'),
                borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
                onTap: () => _showImagePreviewDialog(
                  context,
                  title: path.replaceAll('\\', '/').split('/').last,
                  imageBuilder: (_, _) => Image(
                    image: ResizeImage(
                      ChatPlatformScope.of(context).imageForPath(path),
                      width: 2400,
                      height: 1600,
                      policy: ResizeImagePolicy.fit,
                    ),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => _ImagePreviewFailure(),
                  ),
                ),
                child: Container(
                  width: 116,
                  height: 116,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: ChatTheme.of(context).surface,
                    borderRadius: BorderRadius.circular(
                      context.ianvs.panelRadius,
                    ),
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      context.ianvs.panelRadius,
                    ),
                    border: Border.all(color: ChatTheme.of(context).border),
                  ),
                  child: Image(
                    image: ResizeImage(
                      ChatPlatformScope.of(context).imageForPath(path),
                      width: 232,
                      height: 232,
                      policy: ResizeImagePolicy.fit,
                    ),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: ChatTheme.of(context).textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

List<ChatInputOmission> _distinctOmissions(
  List<ChatInputOmission> existing,
  ChatInputOmission? additional,
) {
  final result = <ChatInputOmission>[];
  final keys = <String>{};
  for (final omission in <ChatInputOmission>[...existing, ?additional]) {
    if (keys.add('${omission.reason.name}:${omission.resource}')) {
      result.add(omission);
    }
  }
  return result;
}

class _InputOmissionNotice extends StatelessWidget {
  const _InputOmissionNotice({required this.omission, required this.user});

  final ChatInputOmission omission;
  final bool user;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 6),
      child: Text(
        'Content omitted · ${omission.resource}',
        style: TextStyle(
          color: ChatTheme.of(context).warning,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

typedef ChatDiagramBuilder =
    Widget Function(BuildContext context, String source);
typedef ChatResourceImageBuilder =
    Widget Function(BuildContext context, Uri uri, String? title, String? alt);

/// No automatic network or local-file access. A host loader is explicit authority.
class ChatResourcePolicy {
  const ChatResourcePolicy({this.imageBuilder});
  final ChatResourceImageBuilder? imageBuilder;
}

class ChatRenderingScope extends InheritedWidget {
  const ChatRenderingScope({
    super.key,
    required super.child,
    this.diagramBuilder,
    this.resourcePolicy = const ChatResourcePolicy(),
  });
  final ChatDiagramBuilder? diagramBuilder;
  final ChatResourcePolicy resourcePolicy;
  static ChatRenderingScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatRenderingScope>();
  @override
  bool updateShouldNotify(ChatRenderingScope oldWidget) =>
      diagramBuilder != oldWidget.diagramBuilder ||
      resourcePolicy != oldWidget.resourcePolicy;
}

class _SelectableMessageMarkdown extends StatelessWidget {
  const _SelectableMessageMarkdown({
    required this.data,
    required this.user,
    required this.onTapLink,
  });
  final String data;
  final bool user;
  final MarkdownTapLinkCallback? onTapLink;
  @override
  Widget build(BuildContext context) => ChatMessageBody(
    text: data,
    user: user,
    onTapLink: onTapLink,
    inputBudget: _ImageDecodeScope.of(context).inputBudget,
    diagramBuilder: ChatRenderingScope.of(context)?.diagramBuilder,
    resourcePolicy:
        ChatRenderingScope.of(context)?.resourcePolicy ??
        const ChatResourcePolicy(),
  );
}

class ChatMessageBody extends StatelessWidget {
  const ChatMessageBody({
    super.key,
    this.inputBudget = const ChatInputBudget(),
    this.resourcePolicy = const ChatResourcePolicy(),
    this.diagramBuilder,
    this.clipboardWriter = markdown.writeIanvsMarkdownClipboard,
    this.documentSelection = false,
    this.softLineBreak,
    required this.text,
    this.user = false,
    this.onTapLink,
  });

  final markdown.IanvsMarkdownClipboardWriter clipboardWriter;
  final bool documentSelection;
  final bool? softLineBreak;
  final String text;
  final ChatInputBudget inputBudget;
  final ChatResourcePolicy resourcePolicy;
  final ChatDiagramBuilder? diagramBuilder;
  final bool user;
  final MarkdownTapLinkCallback? onTapLink;

  @override
  Widget build(BuildContext context) {
    final budget = inputBudget;
    // Let the renderer resolve its own palette, typography and components.
    return markdown.IanvsMarkdown(
      data: text,
      syntaxPreset: markdown.IanvsMarkdownSyntaxPreset.standard,
      selectable: true,
      documentSelection: documentSelection,
      clipboardWriter: clipboardWriter,
      fitContent: true,
      renderBudget: markdown.IanvsMarkdownRenderBudget(
        maxSyntaxTokens: budget.maxMarkdownSyntaxTokens,
        maxFallbackBytes: budget.maxMarkdownFallbackBytes,
      ),
      fallbackBuilder: (context, decision) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            decision.text,
            style: markdown.ianvsMarkdownStyleSheet(context).p,
          ),
          _InputOmissionNotice(
            user: user,
            omission: ChatInputOmission(
              reason: ChatInputOmissionReason.inputLimit,
              resource: 'markdown syntax tokens',
              truncated: true,
              limit: budget.maxMarkdownSyntaxTokens,
              observedAtLeast: decision.syntaxTokens,
            ),
          ),
        ],
      ),
      softLineBreak: softLineBreak ?? user,
      enableFileLinkChips: true,
      onTapLink: onTapLink,
      imageBuilder: (uri, title, alt) =>
          resourcePolicy.imageBuilder?.call(context, uri, title, alt) ??
          _blockedMarkdownImage(context, uri, title, alt),
      diagramBuilder:
          diagramBuilder ?? (context, source) => SelectableText(source),
    );
  }
}

Widget _blockedMarkdownImage(
  BuildContext context,
  Uri uri,
  String? title,
  String? alt,
) {
  final colors = markdown.IanvsMarkdownThemeData.resolve(context);
  final scheme = uri.scheme.trim().toLowerCase();
  final source = switch (scheme) {
    'http' || 'https' when uri.host.trim().isNotEmpty => uri.host.toLowerCase(),
    '' => 'unknown',
    _ => scheme,
  };
  final altText = alt?.trim();
  return ConstrainedBox(
    constraints: BoxConstraints(maxWidth: 320),
    child: Container(
      padding: EdgeInsets.only(left: 8, top: 3, bottom: 3),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(colors.smallRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              [
                'Image blocked · $source',
                if (altText != null && altText.isNotEmpty) altText,
              ].join(' — '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Copy blocked image link',
            visualDensity: VisualDensity.standard,
            iconSize: 16,
            constraints: BoxConstraints(minWidth: 32, minHeight: 32),
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: uri.toString())));
            },
            icon: Icon(Icons.content_copy_rounded),
          ),
        ],
      ),
    ),
  );
}

/// A tool call's protocol status is not the exit status of a host operation.
/// Supply [details] and disable [showDetails] for live execution records.
class _StatusBubble extends StatelessWidget {
  const _StatusBubble({
    required this.message,
    required this.inputBudget,
    required this.previewRevision,
  });

  final ChatMessageView message;
  final ChatInputBudget inputBudget;
  final Object previewRevision;

  @override
  Widget build(BuildContext context) {
    final kind = _stringMetadata(message.metadata, 'kind') ?? 'status';
    // Plans and command catalogs are supporting conversation content, not
    // standalone deliverables. Keep them inline so the reading rhythm matches
    // the selected Codex/ChatGPT reference; reserve framed cards for diffs,
    // errors, permissions, and other actionable results.
    final minimal =
        kind == 'thought' ||
        kind == 'turn' ||
        kind == 'plan' ||
        kind == 'commands';
    final child = switch (kind) {
      'plan' => ChatPlanCard(message: message),
      'diff' => _DiffStatus(message: message),
      'commands' => _CommandsStatus(
        message: message,
        inputBudget: inputBudget,
        previewRevision: previewRevision,
      ),
      'terminal' => _TerminalStatus(
        message: message,
        inputBudget: inputBudget,
        previewRevision: previewRevision,
      ),
      'mode' => _ModeStatus(message: message),
      'thought' => _ThoughtStatus(
        message: message,
        inputBudget: inputBudget,
        previewRevision: previewRevision,
      ),
      'turn' => _TurnStatus(message: message),
      _ => _PlainStatus(message: message),
    };

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 820),
        child: Container(
          width: double.infinity,
          padding: minimal
              ? EdgeInsets.symmetric(vertical: 7)
              : EdgeInsets.all(10),
          decoration: minimal
              ? null
              : BoxDecoration(
                  color: ChatTheme.of(context).surfaceRaised,
                  borderRadius: BorderRadius.circular(
                    context.ianvs.controlRadius,
                  ),
                  border: Border.all(color: ChatTheme.of(context).border),
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              child,
              for (final omission in message.omissions)
                _InputOmissionNotice(omission: omission, user: false),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThoughtStatus extends StatelessWidget {
  const _ThoughtStatus({
    required this.message,
    required this.inputBudget,
    required this.previewRevision,
  });

  final ChatMessageView message;
  final ChatInputBudget inputBudget;
  final Object previewRevision;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(icon: Icons.psychology_alt_outlined, label: 'Thought'),
        if (message.text.isNotEmpty) ...[
          SizedBox(height: 4),
          Text(
            _thoughtText(message.text),
            style: TextStyle(
              color: ChatTheme.of(context).textSecondary,
              height: 1.35,
            ),
          ),
        ],
        _ContentBlocksPreview(
          message: message,
          inputBudget: inputBudget,
          previewRevision: previewRevision,
        ),
      ],
    );
  }
}

String _thoughtText(String value) {
  return value
      .replaceAll(RegExp(r'\*{4,}'), ' · ')
      .replaceAll('**', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

class _TurnStatus extends StatelessWidget {
  const _TurnStatus({required this.message});

  final ChatMessageView message;

  @override
  Widget build(BuildContext context) {
    final stopReason = _stringMetadata(message.metadata, 'stopReason') ?? '';
    return Row(
      children: [
        Expanded(
          child: _SectionHeader(
            icon: Icons.flag_circle_outlined,
            label: message.text.isEmpty ? 'Turn ended' : message.text,
          ),
        ),
        if (stopReason.isNotEmpty)
          _StatusPill(
            label: _wireStopReason(stopReason),
            color: _stopReasonColor(context, stopReason),
          ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: ChatTheme.of(context).primaryDark),
        SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ChatTheme.of(context).textPrimary,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
            ),
          ),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Text(
        _humanizeStatus(label),
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

class _CommandChip extends StatelessWidget {
  const _CommandChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: ChatTheme.of(context).primarySoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: ChatTheme.of(context).primary.withValues(alpha: 0.18),
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: ChatTheme.of(context).primaryDark,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

class _DetailBlock extends StatelessWidget {
  const _DetailBlock({required this.entry, this.maxBodyHeight});

  final _DetailEntry entry;
  final double? maxBodyHeight;

  @override
  Widget build(BuildContext context) {
    final backgroundColor = ChatTheme.of(context).surfaceRaised;
    final value = SelectableText(
      entry.value,
      style: TextStyle(
        color: ChatTheme.of(context).textPrimary,
        fontFamily: context.ianvsTypography.code.fontFamily,
        fontFamilyFallback: context.ianvsTypography.code.fontFamilyFallback,
        fontSize: 13,
        height: 1.4,
      ),
    );
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(context.ianvs.controlRadius),
        border: Border.all(color: ChatTheme.of(context).borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            entry.label,
            style: TextStyle(
              color: ChatTheme.of(context).textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: 0,
            ),
          ),
          if (entry.value.isNotEmpty) ...[
            SizedBox(height: 5),
            if (maxBodyHeight == null)
              value
            else
              ScrollFadeRegion(
                key: ValueKey(
                  'metadata-scroll-region-${entry.label.toLowerCase()}',
                ),
                maxHeight: maxBodyHeight!,
                backgroundColor: backgroundColor,
                showScrollbar: true,
                child: value,
              ),
          ],
          if (entry.omission != null)
            _InputOmissionNotice(omission: entry.omission!, user: false),
        ],
      ),
    );
  }
}

class _BoundedMetadataDetail extends StatefulWidget {
  const _BoundedMetadataDetail({
    super.key,
    required this.label,
    required this.payload,
    required this.inputBudget,
    required this.previewRevision,
  });

  final String label;
  final Object? payload;
  final ChatInputBudget inputBudget;
  final Object previewRevision;

  @override
  State<_BoundedMetadataDetail> createState() => _BoundedMetadataDetailState();
}

class _BoundedMetadataDetailState extends State<_BoundedMetadataDetail> {
  late _DetailEntry _entry = _writeEntry();

  @override
  void didUpdateWidget(covariant _BoundedMetadataDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.payload, oldWidget.payload) ||
        widget.previewRevision != oldWidget.previewRevision ||
        !identical(widget.inputBudget, oldWidget.inputBudget) ||
        widget.label != oldWidget.label) {
      _entry = _writeEntry();
    }
  }

  _DetailEntry _writeEntry() {
    if (widget.label.startsWith('Output')) {
      final output = _toolOutputText(widget.payload);
      if (output != null) return _DetailEntry(widget.label, output);
    }
    final preview = writeBoundedMetadataPreview(
      widget.payload,
      budget: widget.inputBudget,
    );
    return _DetailEntry(
      widget.label,
      preview.omission == null && widget.payload is String
          ? widget.payload! as String
          : preview.text,
      preview.omission,
    );
  }

  @override
  Widget build(BuildContext context) =>
      _DetailBlock(entry: _entry, maxBodyHeight: _toolMetadataDetailMaxHeight);
}

String? _toolOutputText(Object? value, {int depth = 0}) {
  if (value is String) return value;
  if (depth >= 4) return null;
  if (value is List) {
    final parts = <String>[];
    for (final item in value) {
      final text = _toolOutputText(item, depth: depth + 1);
      if (text != null && text.isNotEmpty) parts.add(text);
    }
    return parts.isEmpty ? null : parts.join('\n');
  }
  if (value is! Map) return null;
  final map = _objectMap(value);
  final type = map['type'];
  final text = map['text'];
  if (text is String &&
      (type == null ||
          type == 'text' ||
          type == 'input_text' ||
          type == 'output_text')) {
    return text;
  }
  for (final key in <String>['output', 'content', 'result']) {
    if (!map.containsKey(key)) continue;
    final nested = _toolOutputText(map[key], depth: depth + 1);
    if (nested != null) return nested;
  }
  return null;
}

class _DetailEntry {
  _DetailEntry(this.label, this.value, [this.omission]);

  final String label;
  final String value;
  final ChatInputOmission? omission;
}

bool _hasMetadataDetail(Object? value) =>
    value != null && (value is! String || value.isNotEmpty);

String? _stringMetadata(Map<String, Object?> metadata, String key) {
  final value = metadata[key];
  if (value is String && value.trim().isNotEmpty) return value.trim();
  return null;
}

String? _toolCallIdMetadata(Map<String, Object?> metadata) {
  for (final key in _toolCallIdMetadataKeys) {
    final value = _stringMetadata(metadata, key);
    if (value != null) return value;
  }
  final nested = metadata['toolCall'];
  if (nested is Map) {
    final nestedMetadata = nested.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    for (final key in _toolCallIdMetadataKeys) {
      final value = _stringMetadata(nestedMetadata, key);
      if (value != null) return value;
    }
  }
  return null;
}

Object? _firstMetadataValue(Map<String, Object?> metadata, List<String> keys) {
  for (final key in keys) {
    final value = metadata[key];
    if (value != null) return value;
  }
  return null;
}

int? _numberMetadata(Map<String, Object?> metadata, String key) {
  final value = metadata[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  return null;
}

String _terminalCommand(ChatMessageView message) {
  final command = _stringMetadata(message.metadata, 'command');
  final args = message.metadata['args'];
  if (command == null) return message.text.trim();
  if (args is! List || args.isEmpty) return command;
  final normalizedArgs = args
      .whereType<Object>()
      .map((value) => value.toString().trim())
      .where((value) => value.isNotEmpty)
      .toList();
  if (normalizedArgs.isEmpty) return command;
  return '$command ${normalizedArgs.join(' ')}';
}

String _formatByteCount(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(gb < 10 ? 1 : 0)} GB';
}

List<Map<String, Object?>> _mapList(Object? value) {
  if (value is! List) return [];
  return value.whereType<Map<dynamic, dynamic>>().map((entry) {
    if (entry is Map<String, Object?>) return entry;
    return entry.map((key, value) => MapEntry(key.toString(), value));
  }).toList();
}

List<Map<String, Object?>> _toolImageBlocks(Object? content) {
  final images = <Map<String, Object?>>[];
  for (final item in _mapList(content)) {
    Map<String, Object?> block;
    if (_stringMetadata(item, 'type') == 'content') {
      block = _objectMap(item['content']);
    } else {
      block = item;
    }
    if (_stringMetadata(block, 'type') == 'image') {
      images.add(block);
    }
  }
  return images;
}

List<_ToolDiffProjection> _toolDiffs(Object? content) {
  final diffs = <_ToolDiffProjection>[];
  for (final item in _mapList(content)) {
    if (_stringMetadata(item, 'type') != 'diff') continue;
    final path = _stringMetadata(item, 'path') ?? 'Edited file';
    final oldText = _nullableStringValue(
      _firstMetadataValue(item, ['oldText', 'old_text']),
    );
    final newText = _nullableStringValue(
      _firstMetadataValue(item, ['newText', 'new_text']),
    );
    diffs.add(
      _ToolDiffProjection(path: path, oldText: oldText, newText: newText),
    );
  }
  return diffs;
}

String? _nullableStringValue(Object? value) => value is String ? value : null;

enum _UnifiedDiffLineKind { context, addition, deletion }

class _UnifiedDiffLine {
  const _UnifiedDiffLine({
    required this.kind,
    required this.text,
    this.oldLine,
    this.newLine,
  });

  final _UnifiedDiffLineKind kind;
  final String text;
  final int? oldLine;
  final int? newLine;
}

class _ToolDiffProjection {
  _ToolDiffProjection({
    required this.path,
    required this.oldText,
    required this.newText,
  }) {
    final oldLines = _splitDiffText(oldText);
    final newLines = _splitDiffText(newText);
    var prefix = 0;
    while (prefix < oldLines.length &&
        prefix < newLines.length &&
        oldLines[prefix] == newLines[prefix]) {
      prefix += 1;
    }
    var suffix = 0;
    while (suffix < oldLines.length - prefix &&
        suffix < newLines.length - prefix &&
        oldLines[oldLines.length - suffix - 1] ==
            newLines[newLines.length - suffix - 1]) {
      suffix += 1;
    }

    additionCount = newLines.length - prefix - suffix;
    deletionCount = oldLines.length - prefix - suffix;
    final rows = <_UnifiedDiffLine>[];
    final contextStart = prefix > 2 ? prefix - 2 : 0;
    for (var index = contextStart; index < prefix; index++) {
      rows.add(
        _UnifiedDiffLine(
          kind: _UnifiedDiffLineKind.context,
          text: oldLines[index],
          oldLine: index + 1,
          newLine: index + 1,
        ),
      );
    }
    final oldChangedEnd = oldLines.length - suffix;
    for (var index = prefix; index < oldChangedEnd; index++) {
      rows.add(
        _UnifiedDiffLine(
          kind: _UnifiedDiffLineKind.deletion,
          text: oldLines[index],
          oldLine: index + 1,
        ),
      );
    }
    final newChangedEnd = newLines.length - suffix;
    for (var index = prefix; index < newChangedEnd; index++) {
      rows.add(
        _UnifiedDiffLine(
          kind: _UnifiedDiffLineKind.addition,
          text: newLines[index],
          newLine: index + 1,
        ),
      );
    }
    final visibleSuffix = suffix > 2 ? 2 : suffix;
    for (var offset = 0; offset < visibleSuffix; offset++) {
      final oldIndex = oldLines.length - suffix + offset;
      final newIndex = newLines.length - suffix + offset;
      rows.add(
        _UnifiedDiffLine(
          kind: _UnifiedDiffLineKind.context,
          text: oldLines[oldIndex],
          oldLine: oldIndex + 1,
          newLine: newIndex + 1,
        ),
      );
    }
    if (rows.isEmpty && oldLines.isNotEmpty) {
      rows.add(
        _UnifiedDiffLine(
          kind: _UnifiedDiffLineKind.context,
          text: oldLines.first,
          oldLine: 1,
          newLine: 1,
        ),
      );
    }
    visibleLines = _boundedDiffRows(rows);
    clipboardText = _buildClipboardDiff(
      path: path,
      rows: rows,
      oldText: oldText,
      newText: newText,
    );
  }

  final String path;
  final String? oldText;
  final String? newText;
  late final int additionCount;
  late final int deletionCount;
  late final List<_UnifiedDiffLine> visibleLines;
  late final String clipboardText;
}

List<String> _splitDiffText(String? text) {
  if (text == null || text.isEmpty) return <String>[];
  final lines = text.split('\n');
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  return lines;
}

List<_UnifiedDiffLine> _boundedDiffRows(List<_UnifiedDiffLine> rows) {
  const maxRows = 240;
  if (rows.length <= maxRows) return List.unmodifiable(rows);
  final omitted = rows.length - maxRows + 1;
  return List.unmodifiable([
    ...rows.take(119),
    _UnifiedDiffLine(
      kind: _UnifiedDiffLineKind.context,
      text: '… $omitted lines omitted …',
    ),
    ...rows.skip(rows.length - 120),
  ]);
}

String _buildClipboardDiff({
  required String path,
  required List<_UnifiedDiffLine> rows,
  required String? oldText,
  required String? newText,
}) {
  final buffer = StringBuffer()
    ..writeln('--- a/$path')
    ..writeln('+++ b/$path');
  for (final row in rows) {
    final marker = switch (row.kind) {
      _UnifiedDiffLineKind.addition => '+',
      _UnifiedDiffLineKind.deletion => '-',
      _UnifiedDiffLineKind.context => ' ',
    };
    buffer.writeln('$marker${row.text}');
  }
  if (rows.isEmpty && oldText != newText) {
    buffer
      ..writeln('-${oldText ?? ''}')
      ..writeln('+${newText ?? ''}');
  }
  return buffer.toString();
}

int _lazyMapCount(Object? value) => value is List ? value.length : 0;

Map<String, Object?>? _lazyMapAt(Object? value, int index) {
  if (value is! List || index < 0 || index >= value.length) return null;
  final entry = value[index];
  if (entry is Map<String, Object?>) return entry;
  if (entry is! Map) return null;
  return entry.map((key, value) => MapEntry(key.toString(), value));
}

double _boundedNestedListHeight({
  required int itemCount,
  required double estimatedItemHeight,
  required double maxHeight,
}) {
  final estimated = itemCount * estimatedItemHeight;
  return estimated < maxHeight ? estimated : maxHeight;
}

Map<String, Object?> _mapMetadata(Object? value) {
  if (value is! Map) return <String, Object?>{};
  if (value is Map<String, Object?>) return value;
  return value.map((key, value) => MapEntry(key.toString(), value));
}

String? _resourceTitleFromUri(String uri) {
  final parsed = Uri.tryParse(uri);
  if (parsed == null) return null;
  if (parsed.pathSegments.isNotEmpty) return parsed.pathSegments.last;
  return parsed.host.isEmpty ? null : parsed.host;
}

Map<String, Object?> _objectMap(Object? value) {
  if (value is! Map) return <String, Object?>{};
  if (value is Map<String, Object?>) return value;
  return value.map((key, value) => MapEntry(key.toString(), value));
}

Color _statusColor(BuildContext context, String status) {
  final normalized = _normalizedStatusToken(status);
  return switch (normalized) {
    'completed' || 'applied' => ChatTheme.of(context).success,
    'in_progress' ||
    'progress' ||
    'running' ||
    'started' => ChatTheme.of(context).primaryDark,
    'failed' || 'error' || 'rejected' => ChatTheme.of(context).danger,
    'cancelled' || 'canceled' => ChatTheme.of(context).textSecondary,
    _ => ChatTheme.of(context).warning,
  };
}

String _humanizeStatus(String value) {
  final cleaned = value.replaceFirst('ToolCallStatus.', '').trim();
  final spaced = cleaned
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match.group(1)} ${match.group(2)}',
      )
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (spaced.isEmpty) return 'unknown';
  final normalized = spaced.toLowerCase();
  return normalized[0].toUpperCase() + normalized.substring(1);
}

String _normalizedStatusToken(String value) {
  final cleaned = value.replaceFirst('ToolCallStatus.', '').trim();
  if (cleaned.isEmpty) return 'unknown';
  return cleaned
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match.group(1)}_${match.group(2)}',
      )
      .replaceAll(RegExp(r'[\s-]+'), '_')
      .toLowerCase();
}

String _wireStopReason(String value) {
  return switch (value) {
    'endTurn' => 'end turn',
    'maxTokens' => 'max tokens',
    'maxTurnRequests' => 'max turn requests',
    _ => value.replaceAll('_', ' '),
  };
}

Color _stopReasonColor(BuildContext context, String value) {
  return switch (value) {
    'endTurn' => ChatTheme.of(context).success,
    'cancelled' => ChatTheme.of(context).textSecondary,
    'maxTokens' || 'maxTurnRequests' => ChatTheme.of(context).warning,
    'refusal' => ChatTheme.of(context).danger,
    _ => ChatTheme.of(context).primaryDark,
  };
}
