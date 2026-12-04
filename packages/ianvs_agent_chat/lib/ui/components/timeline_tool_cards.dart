part of 'chat_timeline.dart';

class ChatToolCard extends StatefulWidget {
  const ChatToolCard({
    super.key,
    required this.message,
    this.inputBudget = const ChatInputBudget(),
    this.showDetails = true,
    this.details,
    this.footer,
    this.expanded,
    this.onExpandedChanged,
  });
  final ChatMessageView message;
  final ChatInputBudget inputBudget;
  final bool showDetails;
  final Widget? details;
  final Widget? footer;
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;
  @override
  State<ChatToolCard> createState() => _ChatToolCardState();
}

class _ChatToolCardState extends State<ChatToolCard> {
  late ChatImageDecodeBudgetLedger ledger;
  @override
  void initState() {
    super.initState();
    widget.inputBudget.validate();
    ledger = ChatImageDecodeBudgetLedger(budget: widget.inputBudget);
  }

  @override
  void didUpdateWidget(covariant ChatToolCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.inputBudget, widget.inputBudget)) {
      widget.inputBudget.validate();
      ledger = ChatImageDecodeBudgetLedger(budget: widget.inputBudget);
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChatToolCardContent(
          message: widget.message,
          inputBudget: widget.inputBudget,
          showDetails: widget.showDetails,
          expanded: widget.expanded,
          onExpandedChanged: widget.onExpandedChanged,
        ),
        if (widget.details != null) widget.details!,
        if (widget.footer != null) widget.footer!,
      ],
    );
    if (context.dependOnInheritedWidgetOfExactType<_ImageDecodeScope>() !=
        null) {
      return content;
    }
    return _ImageDecodeScope(
      ledger: ledger,
      decoder: const DartUiBoundedImageDecoder(),
      inputBudget: widget.inputBudget,
      child: content,
    );
  }
}

class _ChatToolCardContent extends StatelessWidget {
  const _ChatToolCardContent({
    required this.message,
    required this.inputBudget,
    required this.showDetails,
    this.expanded,
    this.onExpandedChanged,
  });

  final ChatMessageView message;
  final ChatInputBudget inputBudget;
  final bool showDetails;
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;

  @override
  Widget build(BuildContext context) {
    final parsed = ToolPresentationSource.fromMessage(message);
    final images = _toolImageBlocks(parsed.content);
    final diffs = _toolDiffs(parsed.content);
    Widget? richDetails;
    if (showDetails && (images.isNotEmpty || diffs.isNotEmpty)) {
      final statusSummary = _ToolGroupStatusSummary.from(context, [parsed]);
      richDetails = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (images.isNotEmpty)
            _ToolImageActivity(images: images, statusSummary: statusSummary),
          if (images.isNotEmpty && diffs.isNotEmpty) SizedBox(height: 8),
          if (diffs.isNotEmpty)
            _ToolDiffActivity(diffs: diffs, statusSummary: statusSummary),
        ],
      );
    }
    if (richDetails != null && expanded == null && onExpandedChanged == null) {
      return richDetails;
    }
    return _ToolActivityRow(
      key: parsed.id.isEmpty
          ? ObjectKey(message)
          : ValueKey('tool-activity-${parsed.id}'),
      parsed: parsed,
      presentation: ToolPresentationScope.of(context).resolve(parsed),
      inputBudget: inputBudget,
      showDetails: showDetails,
      detailsContent: richDetails,
      expanded: expanded,
      onExpandedChanged: onExpandedChanged,
    );
  }
}

class _ToolGroupBubble extends StatelessWidget {
  const _ToolGroupBubble({
    required this.messages,
    required this.inputBudget,
    required this.expanded,
    required this.onExpansionChanged,
  });

  final List<ChatMessageView> messages;
  final ChatInputBudget inputBudget;
  final bool expanded;
  final ValueChanged<bool> onExpansionChanged;

  @override
  Widget build(BuildContext context) {
    final toolMessages = messages
        .where((message) => message.role == ChatMessageRole.tool)
        .toList(growable: false);
    final parsedTools = toolMessages
        .map(ToolPresentationSource.fromMessage)
        .toList();
    final richMessages = <ChatMessageView>[];
    final ordinaryMessages = <ChatMessageView>[];
    final imageBlocks = <Map<String, Object?>>[];
    final diffs = <_ToolDiffProjection>[];
    for (var index = 0; index < toolMessages.length; index++) {
      final images = _toolImageBlocks(parsedTools[index].content);
      final toolDiffs = _toolDiffs(parsedTools[index].content);
      if (images.isEmpty && toolDiffs.isEmpty) {
        ordinaryMessages.add(toolMessages[index]);
      } else {
        richMessages.add(toolMessages[index]);
        imageBlocks.addAll(images);
        diffs.addAll(toolDiffs);
      }
    }
    if (imageBlocks.isNotEmpty || diffs.isNotEmpty) {
      final richTools = richMessages
          .map(ToolPresentationSource.fromMessage)
          .toList(growable: false);
      final ordinaryActivity = messages
          .where(
            (message) =>
                _isToolGroupThinkingMessage(message) ||
                ordinaryMessages.any((tool) => identical(tool, message)),
          )
          .toList(growable: false);
      final statusSummary = _ToolGroupStatusSummary.from(context, richTools);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (imageBlocks.isNotEmpty)
            _ToolImageActivity(
              images: imageBlocks,
              statusSummary: statusSummary,
            ),
          if (imageBlocks.isNotEmpty && diffs.isNotEmpty) SizedBox(height: 8),
          if (diffs.isNotEmpty)
            _ToolDiffActivity(diffs: diffs, statusSummary: statusSummary),
          if (ordinaryMessages.isNotEmpty) SizedBox(height: 8),
          if (ordinaryMessages.length == 1 && ordinaryActivity.length == 1)
            ChatToolCard(
              message: ordinaryMessages.single,
              inputBudget: inputBudget,
            )
          else if (ordinaryMessages.isNotEmpty)
            _ToolGroupBubble(
              messages: ordinaryActivity,
              inputBudget: inputBudget,
              expanded: expanded,
              onExpansionChanged: onExpansionChanged,
            ),
        ],
      );
    }
    final statusSummary = _ToolGroupStatusSummary.from(context, parsedTools);

    return _ToolFrame(
      child: _ToolGroupDisclosure(
        parsedTools: parsedTools,
        activityMessages: messages,
        inputBudget: inputBudget,
        statusSummary: statusSummary,
        expanded: expanded,
        onExpansionChanged: onExpansionChanged,
      ),
    );
  }
}

class _ToolImageActivity extends StatefulWidget {
  const _ToolImageActivity({required this.images, required this.statusSummary});

  final List<Map<String, Object?>> images;
  final _ToolGroupStatusSummary statusSummary;

  @override
  State<_ToolImageActivity> createState() => _ToolImageActivityState();
}

class _ToolImageActivityState extends State<_ToolImageActivity> {
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final visibleCount = widget.images.length.clamp(0, 4);
    final complete = widget.statusSummary.label == 'completed';
    return _ToolFrame(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: Material(
          color: Colors.transparent,
          child: ExpansionTile(
            key: ValueKey('tool-image-activity-toggle'),
            initiallyExpanded: false,
            maintainState: true,
            tilePadding: EdgeInsets.symmetric(horizontal: 2),
            childrenPadding: EdgeInsets.fromLTRB(2, 0, 2, 8),
            onExpansionChanged: (value) => setState(() => _expanded = value),
            leading: Icon(
              Icons.photo_library_outlined,
              size: 17,
              color: ChatTheme.of(context).textSecondary,
            ),
            title: Text(
              '${complete ? 'Viewed' : 'Viewing'} ${widget.images.length} '
              'image${widget.images.length == 1 ? '' : 's'}',
              style: TextStyle(
                color: ChatTheme.of(context).textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            children: !_expanded
                ? <Widget>[]
                : [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var index = 0; index < visibleCount; index++)
                            _ImageContentBlock(
                              block: widget.images[index],
                              compact: true,
                            ),
                          if (widget.images.length > visibleCount)
                            Container(
                              width: 116,
                              height: 116,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: ChatTheme.of(context).surfaceRaised,
                                borderRadius: BorderRadius.circular(
                                  context.ianvs.panelRadius,
                                ),
                                border: Border.all(
                                  color: ChatTheme.of(context).border,
                                ),
                              ),
                              child: Text(
                                '+${widget.images.length - visibleCount}',
                                style: TextStyle(
                                  color: ChatTheme.of(context).textSecondary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
          ),
        ),
      ),
    );
  }
}

class _ToolDiffActivity extends StatefulWidget {
  const _ToolDiffActivity({required this.diffs, required this.statusSummary});

  final List<_ToolDiffProjection> diffs;
  final _ToolGroupStatusSummary statusSummary;

  @override
  State<_ToolDiffActivity> createState() => _ToolDiffActivityState();
}

class _ToolDiffActivityState extends State<_ToolDiffActivity> {
  @override
  Widget build(BuildContext context) {
    final diffs = _coalesceToolDiffs(widget.diffs);
    final additionCount = diffs.fold<int>(
      0,
      (total, diff) => total + diff.additionCount,
    );
    final deletionCount = diffs.fold<int>(
      0,
      (total, diff) => total + diff.deletionCount,
    );
    final complete = widget.statusSummary.label == 'completed';
    return _ToolFrame(
      child: Container(
        key: ValueKey('tool-diff-activity-card'),
        width: double.infinity,
        decoration: BoxDecoration(
          color: ChatTheme.of(context).surface,
          borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
          border: Border.all(color: ChatTheme.of(context).border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Row(
                children: [
                  Container(
                    key: ValueKey('tool-diff-activity-icon'),
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: ChatTheme.of(context).surfaceRaised,
                      borderRadius: BorderRadius.circular(
                        context.ianvs.panelRadius,
                      ),
                    ),
                    child: Icon(
                      Icons.note_add_outlined,
                      size: 23,
                      color: ChatTheme.of(context).textSecondary,
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${complete ? 'Edited' : 'Editing'} ${diffs.length} '
                          'file${diffs.length == 1 ? '' : 's'}',
                          style: TextStyle(
                            color: ChatTheme.of(context).textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 3),
                        _DiffCounts(
                          additions: additionCount,
                          deletions: deletionCount,
                          fontSize: 12,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: ChatTheme.of(context).borderSoft),
            for (var index = 0; index < diffs.length; index++) ...[
              _HoverDiffFileRow(diff: diffs[index]),
              if (index != diffs.length - 1)
                Divider(height: 1, color: ChatTheme.of(context).borderSoft),
            ],
          ],
        ),
      ),
    );
  }
}

List<_ToolDiffProjection> _coalesceToolDiffs(List<_ToolDiffProjection> diffs) {
  final byPath = <String, _ToolDiffProjection>{};
  for (final diff in diffs) {
    final previous = byPath[diff.path];
    byPath[diff.path] = previous == null
        ? diff
        : _ToolDiffProjection(
            path: diff.path,
            oldText: previous.oldText ?? diff.oldText,
            newText: diff.newText ?? previous.newText,
          );
  }
  return List.unmodifiable(byPath.values);
}

String _displayDiffPath(BuildContext context, String rawPath) {
  final normalized = rawPath.replaceAll('\\', '/');
  final workspace = ChatPlatformScope.of(
    context,
  ).workingDirectory().replaceAll('\\', '/');
  if (normalized.startsWith('$workspace/')) {
    return normalized.substring(workspace.length + 1);
  }
  return normalized;
}

class _DiffPathLabel extends StatelessWidget {
  const _DiffPathLabel({required this.path, required this.fontSize});

  final String path;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final displayPath = _displayDiffPath(context, path);
    final separator = displayPath.lastIndexOf('/');
    final directory = separator < 0
        ? ''
        : displayPath.substring(0, separator + 1);
    final filename = separator < 0
        ? displayPath
        : displayPath.substring(separator + 1);
    return Text.rich(
      TextSpan(
        children: [
          if (directory.isNotEmpty)
            TextSpan(
              text: directory,
              style: TextStyle(
                color: ChatTheme.of(context).textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          TextSpan(
            text: filename,
            style: TextStyle(
              color: ChatTheme.of(context).textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      semanticsLabel: displayPath,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: fontSize, height: 1.25),
    );
  }
}

class _DiffCounts extends StatelessWidget {
  const _DiffCounts({
    required this.additions,
    required this.deletions,
    required this.fontSize,
  });

  final int additions;
  final int deletions;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '+$additions',
          style: TextStyle(
            color: ChatTheme.of(context).success,
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
        SizedBox(width: 5),
        Text(
          '-$deletions',
          style: TextStyle(
            color: ChatTheme.of(context).danger,
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _HoverDiffFileRow extends StatefulWidget {
  const _HoverDiffFileRow({required this.diff});

  final _ToolDiffProjection diff;

  @override
  State<_HoverDiffFileRow> createState() => _HoverDiffFileRowState();
}

class _HoverDiffFileRowState extends State<_HoverDiffFileRow> {
  final _rowKey = GlobalKey();
  OverlayEntry? _overlayEntry;
  Timer? _hideTimer;
  var _rowHovered = false;
  var _previewHovered = false;

  bool get _active => _rowHovered || _previewHovered;

  @override
  void didUpdateWidget(covariant _HoverDiffFileRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_overlayEntry != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active) _showOverlay();
      });
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _removeOverlay();
    super.dispose();
  }

  void _showFromRow() {
    _hideTimer?.cancel();
    if (!_rowHovered) setState(() => _rowHovered = true);
    _showOverlay();
  }

  void _showOverlay() {
    final rowBox = _rowKey.currentContext?.findRenderObject();
    final overlay = Overlay.of(context, rootOverlay: true);
    final overlayBox = overlay.context.findRenderObject();
    if (rowBox is! RenderBox || overlayBox is! RenderBox) return;

    final rowOrigin = overlayBox.globalToLocal(
      rowBox.localToGlobal(Offset.zero),
    );
    const horizontalInset = 40.0;
    const itemOverlap = 8.0;
    final previewRight = (rowOrigin.dx + rowBox.size.width)
        .clamp(12.0, overlayBox.size.width - 12)
        .toDouble();
    final left = (rowOrigin.dx + horizontalInset)
        .clamp(12.0, previewRight)
        .toDouble();
    final right = overlayBox.size.width - previewRight;
    final rowCenter = rowOrigin.dy + rowBox.size.height / 2;
    final openAbove = rowCenter >= overlayBox.size.height / 2;
    final top = openAbove
        ? null
        : rowOrigin.dy + rowBox.size.height - itemOverlap;
    final bottom = openAbove
        ? overlayBox.size.height - rowOrigin.dy - itemOverlap
        : null;
    const previewChromeHeight = 50.0;
    final availablePreviewHeight = openAbove
        ? rowOrigin.dy + itemOverlap - 12
        : overlayBox.size.height -
              rowOrigin.dy -
              rowBox.size.height +
              itemOverlap -
              12;
    final maxContentHeight = (availablePreviewHeight - previewChromeHeight)
        .clamp(0.0, _nestedDetailsMaxHeight)
        .toDouble();

    _removeOverlay();
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        left: left,
        right: right,
        top: top,
        bottom: bottom,
        child: Material(
          type: MaterialType.transparency,
          child: MouseRegion(
            key: ValueKey('tool-diff-hover-preview-region-${widget.diff.path}'),
            onEnter: (_) => _enterPreview(),
            onExit: (_) => _leavePreview(),
            child: _ToolDiffHoverPreview(
              diff: widget.diff,
              maxContentHeight: maxContentHeight,
            ),
          ),
        ),
      ),
    );
    _overlayEntry = entry;
    overlay.insert(entry);
  }

  void _leaveRow() {
    if (_rowHovered) setState(() => _rowHovered = false);
    _scheduleHide();
  }

  void _enterPreview() {
    _hideTimer?.cancel();
    if (!_previewHovered && mounted) {
      setState(() => _previewHovered = true);
    }
  }

  void _leavePreview() {
    if (_previewHovered && mounted) {
      setState(() => _previewHovered = false);
    }
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(Duration(milliseconds: 100), () {
      if (!mounted || _active) return;
      _removeOverlay();
    });
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  @override
  Widget build(BuildContext context) {
    final displayPath = _displayDiffPath(context, widget.diff.path);
    return Semantics(
      label: 'Preview diff for $displayPath',
      child: SizedBox(
        key: _rowKey,
        child: MouseRegion(
          key: ValueKey('tool-diff-file-row-${widget.diff.path}'),
          cursor: SystemMouseCursors.basic,
          onEnter: (_) => _showFromRow(),
          onExit: (_) => _leaveRow(),
          child: Container(
            key: ValueKey('tool-diff-file-row-surface-${widget.diff.path}'),
            color: _active
                ? ChatTheme.of(context).surfaceRaised
                : Colors.transparent,
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: _DiffPathLabel(path: widget.diff.path, fontSize: 13.5),
                ),
                SizedBox(width: 10),
                SizedBox(
                  key: ValueKey(
                    'tool-diff-file-row-preview-affordance-${widget.diff.path}',
                  ),
                  width: 18,
                  child: _active
                      ? Icon(
                          Icons.visibility_outlined,
                          size: 15,
                          color: ChatTheme.of(context).textTertiary,
                        )
                      : null,
                ),
                SizedBox(width: 8),
                _DiffCounts(
                  additions: widget.diff.additionCount,
                  deletions: widget.diff.deletionCount,
                  fontSize: 12,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolDiffHoverPreview extends StatelessWidget {
  const _ToolDiffHoverPreview({
    required this.diff,
    required this.maxContentHeight,
  });

  final _ToolDiffProjection diff;
  final double maxContentHeight;

  @override
  Widget build(BuildContext context) {
    final lines = diff.visibleLines;
    final language = _diffLanguageForPath(diff.path);
    final desiredContentHeight = _boundedNestedListHeight(
      itemCount: lines.length,
      estimatedItemHeight: 23,
      maxHeight: _nestedDetailsMaxHeight,
    );
    final contentHeight = desiredContentHeight < maxContentHeight
        ? desiredContentHeight
        : maxContentHeight;
    return Container(
      key: ValueKey('tool-diff-hover-preview-${diff.path}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surface,
        border: Border.all(color: ChatTheme.of(context).border),
        borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
        boxShadow: kElevationToShadow[8]!,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(child: _DiffPathLabel(path: diff.path, fontSize: 13)),
                _DiffCounts(
                  additions: diff.additionCount,
                  deletions: diff.deletionCount,
                  fontSize: 12,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: ChatTheme.of(context).borderSoft),
          ColoredBox(
            color: ChatTheme.of(context).surfaceRaised,
            child: SizedBox(
              height: contentHeight,
              child: ListView.builder(
                key: ValueKey('tool-diff-lines-${diff.path}'),
                primary: false,
                itemExtent: 23,
                itemCount: lines.length,
                itemBuilder: (context, index) =>
                    _UnifiedDiffLineRow(line: lines[index], language: language),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UnifiedDiffLineRow extends StatelessWidget {
  const _UnifiedDiffLineRow({required this.line, required this.language});

  final _UnifiedDiffLine line;
  final String? language;

  @override
  Widget build(BuildContext context) {
    final codeStyle = TextStyle(
      color: ChatTheme.of(context).textPrimary,
      fontFamily: context.ianvsTypography.code.fontFamily,
      fontFamilyFallback: context.ianvsTypography.code.fontFamilyFallback,
      fontSize: 11,
      height: 1.25,
    );
    final codeSpan = markdownHighlightedCodeSpan(
      line.text,
      language: language,
      baseStyle: codeStyle,
      brightness: Theme.of(context).brightness,
    );
    final background = switch (line.kind) {
      _UnifiedDiffLineKind.addition => ChatTheme.of(
        context,
      ).success.withValues(alpha: 0.10),
      _UnifiedDiffLineKind.deletion => ChatTheme.of(
        context,
      ).danger.withValues(alpha: 0.09),
      _UnifiedDiffLineKind.context => Colors.transparent,
    };
    final accent = switch (line.kind) {
      _UnifiedDiffLineKind.addition => ChatTheme.of(context).success,
      _UnifiedDiffLineKind.deletion => ChatTheme.of(context).danger,
      _UnifiedDiffLineKind.context => ChatTheme.of(context).textTertiary,
    };
    final marker = switch (line.kind) {
      _UnifiedDiffLineKind.addition => '+',
      _UnifiedDiffLineKind.deletion => '-',
      _UnifiedDiffLineKind.context => ' ',
    };
    return SizedBox(
      height: 23,
      child: ColoredBox(
        color: background,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 3,
              child: ColoredBox(
                color: line.kind == _UnifiedDiffLineKind.context
                    ? Colors.transparent
                    : accent,
              ),
            ),
            ColoredBox(
              color: ChatTheme.of(context).surfaceMuted.withValues(alpha: 0.54),
              child: Row(
                children: [
                  _DiffLineNumber(value: line.oldLine),
                  _DiffLineNumber(value: line.newLine),
                ],
              ),
            ),
            SizedBox(
              width: 20,
              child: Center(
                child: Text(
                  marker,
                  style: TextStyle(
                    color: accent,
                    fontFamily: context.ianvsTypography.code.fontFamily,
                    fontFamilyFallback:
                        context.ianvsTypography.code.fontFamilyFallback,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text.rich(
                  codeSpan,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: codeStyle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String? _diffLanguageForPath(String path) {
  final normalized = path.toLowerCase();
  if (normalized.endsWith('.dart')) return 'dart';
  if (normalized.endsWith('.js') || normalized.endsWith('.jsx')) {
    return 'javascript';
  }
  if (normalized.endsWith('.ts') || normalized.endsWith('.tsx')) {
    return 'typescript';
  }
  if (normalized.endsWith('.json')) return 'json';
  if (normalized.endsWith('.py')) return 'python';
  if (normalized.endsWith('.rs')) return 'rust';
  if (normalized.endsWith('.go')) return 'go';
  if (normalized.endsWith('.md')) return 'markdown';
  if (normalized.endsWith('.yaml') || normalized.endsWith('.yml')) {
    return 'yaml';
  }
  if (normalized.endsWith('.html') || normalized.endsWith('.xml')) {
    return 'xml';
  }
  if (normalized.endsWith('.css')) return 'css';
  if (normalized.endsWith('.sh') || normalized.endsWith('.zsh')) {
    return 'shell';
  }
  if (normalized.endsWith('.swift')) return 'swift';
  if (normalized.endsWith('.kt')) return 'kotlin';
  if (normalized.endsWith('.java')) return 'java';
  if (normalized.endsWith('.sql')) return 'sql';
  return null;
}

class _DiffLineNumber extends StatelessWidget {
  const _DiffLineNumber({required this.value});

  final int? value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      padding: EdgeInsets.only(right: 6),
      alignment: Alignment.centerRight,
      child: Text(
        value?.toString() ?? '',
        style: TextStyle(
          color: ChatTheme.of(context).textTertiary,
          fontFamily: context.ianvsTypography.code.fontFamily,
          fontFamilyFallback: context.ianvsTypography.code.fontFamilyFallback,
          fontSize: 10,
          height: 1.2,
        ),
      ),
    );
  }
}

class _ToolFrame extends StatelessWidget {
  const _ToolFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 760),
        child: child,
      ),
    );
  }
}

class _ToolCallCard extends StatefulWidget {
  const _ToolCallCard({required this.parsed, required this.inputBudget});

  final ToolPresentationSource parsed;
  final ChatInputBudget inputBudget;

  @override
  State<_ToolCallCard> createState() => _ToolCallCardState();
}

class _ToolCallCardState extends State<_ToolCallCard> {
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final parsed = widget.parsed;
    final hasDetails =
        parsed.id.isNotEmpty ||
        parsed.kind.isNotEmpty ||
        parsed.locations.isNotEmpty ||
        _hasMetadataDetail(parsed.content) ||
        _hasMetadataDetail(parsed.input) ||
        _hasMetadataDetail(parsed.output);
    final details = !_expanded
        ? <Widget>[]
        : <Widget>[
            if (parsed.id.isNotEmpty)
              _DetailBlock(entry: _DetailEntry('Call ID', parsed.id)),
            if (parsed.kind.isNotEmpty)
              _DetailBlock(entry: _DetailEntry('Kind', parsed.kind)),
            if (parsed.locations.isNotEmpty)
              _DetailBlock(
                entry: _DetailEntry('Locations', parsed.locations.join('\n')),
              ),
            if (_hasMetadataDetail(parsed.content))
              _BoundedMetadataDetail(
                key: ValueKey('tool-content-preview'),
                label: 'Content',
                payload: parsed.content,
                inputBudget: widget.inputBudget,
                previewRevision: parsed.previewRevision,
              ),
            if (_hasMetadataDetail(parsed.input))
              _BoundedMetadataDetail(
                key: ValueKey('tool-input-preview'),
                label: 'Input',
                payload: parsed.input,
                inputBudget: widget.inputBudget,
                previewRevision: parsed.previewRevision,
              ),
            if (_hasMetadataDetail(parsed.output))
              _BoundedMetadataDetail(
                key: ValueKey('tool-output-preview'),
                label: 'Output',
                payload: parsed.output,
                inputBudget: widget.inputBudget,
                previewRevision: parsed.previewRevision,
              ),
          ];

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surfaceRaised,
        borderRadius: BorderRadius.circular(context.ianvs.controlRadius),
        border: Border.all(color: ChatTheme.of(context).border),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: !hasDetails
            ? Padding(
                padding: EdgeInsets.all(10),
                child: _ToolHeader(parsed: parsed),
              )
            : Material(
                color: Colors.transparent,
                child: ExpansionTile(
                  tilePadding: EdgeInsets.fromLTRB(10, 0, 10, 0),
                  childrenPadding: EdgeInsets.fromLTRB(10, 0, 10, 10),
                  initiallyExpanded: false,
                  maintainState: true,
                  onExpansionChanged: (expanded) {
                    if (_expanded == expanded) return;
                    setState(() => _expanded = expanded);
                  },
                  leading: Icon(
                    Icons.build_circle_outlined,
                    color: ChatTheme.of(context).textSecondary,
                    size: 16,
                  ),
                  title: _ToolHeader(parsed: parsed, compact: true),
                  children: _expanded
                      ? [
                          for (final detail in details) ...[
                            detail,
                            if (detail != details.last) SizedBox(height: 6),
                          ],
                        ]
                      : <Widget>[],
                ),
              ),
      ),
    );
  }
}

class _ToolGroupDisclosure extends StatefulWidget {
  const _ToolGroupDisclosure({
    required this.parsedTools,
    required this.activityMessages,
    required this.inputBudget,
    required this.statusSummary,
    required this.expanded,
    required this.onExpansionChanged,
  });

  final List<ToolPresentationSource> parsedTools;
  final List<ChatMessageView> activityMessages;
  final ChatInputBudget inputBudget;
  final _ToolGroupStatusSummary statusSummary;
  final bool expanded;
  final ValueChanged<bool> onExpansionChanged;

  @override
  State<_ToolGroupDisclosure> createState() => _ToolGroupDisclosureState();
}

class _ToolGroupDisclosureState extends State<_ToolGroupDisclosure> {
  var _hovered = false;

  Widget _buildToolActivityRow(ChatMessageView message) {
    final parsed = ToolPresentationSource.fromMessage(message);
    return _ToolActivityRow(
      key: parsed.id.isEmpty
          ? ObjectKey(message)
          : ValueKey('tool-activity-${parsed.id}'),
      parsed: parsed,
      presentation: ToolPresentationScope.of(context).resolve(parsed),
      inputBudget: widget.inputBudget,
    );
  }

  @override
  Widget build(BuildContext context) {
    final presentationRegistry = ToolPresentationScope.of(context);
    final expanded = widget.expanded;
    final foreground = _hovered && !expanded
        ? ChatTheme.of(context).textPrimary
        : ChatTheme.of(context).textSecondary;
    final showChevron = _hovered;
    final statusLabel = widget.statusSummary.label == 'completed'
        ? null
        : _humanizeStatus(widget.statusSummary.label);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            label: presentationRegistry.groupSummary(widget.parsedTools),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('tool-call-group-toggle'),
                borderRadius: BorderRadius.circular(
                  context.ianvs.controlRadius,
                ),
                hoverColor: Colors.transparent,
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
                onTap: () => widget.onExpansionChanged(!expanded),
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TweenAnimationBuilder<Color?>(
                        duration: Duration(milliseconds: 150),
                        curve: Curves.easeOutCubic,
                        tween: ColorTween(end: foreground),
                        builder: (context, color, child) => Icon(
                          presentationRegistry.groupIcon(widget.parsedTools),
                          color: color,
                          size: 18,
                        ),
                      ),
                      SizedBox(width: 9),
                      Flexible(
                        child: AnimatedDefaultTextStyle(
                          key: ValueKey('tool-call-group-summary'),
                          duration: Duration(milliseconds: 150),
                          curve: Curves.easeOutCubic,
                          style: TextStyle(
                            color: foreground,
                            fontSize: 13.5,
                            height: 1.3,
                            fontWeight: _hovered && !expanded
                                ? FontWeight.w600
                                : FontWeight.w600,
                            letterSpacing: 0,
                          ),
                          child: Text(
                            presentationRegistry.groupSummary(
                              widget.parsedTools,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (statusLabel != null) ...[
                        SizedBox(width: 8),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            color: widget.statusSummary.color,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      SizedBox(width: 3),
                      AnimatedOpacity(
                        key: ValueKey('tool-call-group-chevron-opacity'),
                        duration: Duration(milliseconds: 120),
                        curve: Curves.easeOut,
                        opacity: showChevron ? 1 : 0,
                        child: AnimatedRotation(
                          key: ValueKey('tool-call-group-chevron'),
                          duration: Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          turns: expanded ? 0.25 : 0,
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    key: ValueKey('tool-call-group-details'),
                    padding: EdgeInsets.fromLTRB(0, 5, 0, 7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final message in widget.activityMessages) ...[
                          if (_isToolGroupThinkingMessage(message))
                            _ThoughtStatus(
                              message: message,
                              inputBudget: widget.inputBudget,
                              previewRevision: message.revision,
                            )
                          else
                            _buildToolActivityRow(message),
                          if (message != widget.activityMessages.last)
                            SizedBox(height: 6),
                        ],
                      ],
                    ),
                  )
                : SizedBox.shrink(
                    key: ValueKey('tool-call-group-details-collapsed'),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ToolActivityRow extends StatefulWidget {
  const _ToolActivityRow({
    super.key,
    required this.parsed,
    required this.presentation,
    required this.inputBudget,
    this.showDetails = true,
    this.detailsContent,
    this.expanded,
    this.onExpandedChanged,
  });

  final ToolPresentationSource parsed;
  final ToolActivityPresentation presentation;
  final ChatInputBudget inputBudget;
  final bool showDetails;
  final Widget? detailsContent;
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;

  @override
  State<_ToolActivityRow> createState() => _ToolActivityRowState();
}

class _ToolActivityRowState extends State<_ToolActivityRow> {
  var _expanded = false;
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final parsed = widget.parsed;
    final presentation = widget.presentation;
    final expanded = widget.expanded ?? _expanded;
    final hasDetails =
        widget.showDetails &&
        (parsed.id.isNotEmpty ||
            parsed.kind.isNotEmpty ||
            parsed.locations.isNotEmpty ||
            _hasMetadataDetail(parsed.content) ||
            _hasMetadataDetail(parsed.input) ||
            _hasMetadataDetail(parsed.output));
    final statusKind = _toolGroupStatusKind(parsed.status);
    final statusLabel = statusKind == _ToolGroupStatusKind.completed
        ? null
        : _humanizeStatus(parsed.status);
    final foreground = _hovered && !expanded
        ? ChatTheme.of(context).textPrimary
        : ChatTheme.of(context).textSecondary;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Semantics(
        container: true,
        button: hasDetails,
        expanded: hasDetails ? expanded : null,
        label: presentation.semanticLabel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('tool-activity-toggle-${parsed.id}'),
                borderRadius: BorderRadius.circular(
                  context.ianvs.controlRadius,
                ),
                hoverColor: Colors.transparent,
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
                onTap:
                    hasDetails &&
                        (widget.expanded == null ||
                            widget.onExpandedChanged != null)
                    ? () {
                        if (widget.expanded == null) {
                          setState(() => _expanded = !expanded);
                        }
                        widget.onExpandedChanged?.call(!expanded);
                      }
                    : null,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      TweenAnimationBuilder<Color?>(
                        duration: Duration(milliseconds: 150),
                        curve: Curves.easeOutCubic,
                        tween: ColorTween(end: foreground),
                        builder: (context, color, child) =>
                            Icon(presentation.icon, size: 17, color: color),
                      ),
                      SizedBox(width: 9),
                      Expanded(
                        child: Tooltip(
                          message: presentation.semanticLabel,
                          waitDuration: Duration(milliseconds: 450),
                          child: Text.rich(
                            TextSpan(
                              style: TextStyle(
                                color: foreground,
                                fontSize: 13,
                                height: 1.35,
                                fontWeight: _hovered && !expanded
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                              children: [
                                TextSpan(text: presentation.action),
                                if (presentation.subject.isNotEmpty) ...[
                                  TextSpan(text: ' '),
                                  TextSpan(
                                    text: presentation.subject,
                                    style: TextStyle(
                                      decoration: presentation.linkSubject
                                          ? TextDecoration.underline
                                          : TextDecoration.none,
                                      decorationColor: ChatTheme.of(
                                        context,
                                      ).textTertiary,
                                      decorationStyle:
                                          TextDecorationStyle.dotted,
                                    ),
                                  ),
                                ],
                                if (presentation.suffix.isNotEmpty)
                                  TextSpan(text: ' ${presentation.suffix}'),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (statusLabel != null) ...[
                        SizedBox(width: 8),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            color: _statusColor(context, parsed.status),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (hasDetails) ...[
                        SizedBox(width: 4),
                        AnimatedOpacity(
                          key: ValueKey(
                            'tool-activity-chevron-opacity-${parsed.id}',
                          ),
                          duration: Duration(milliseconds: 120),
                          curve: Curves.easeOut,
                          opacity: _hovered ? 1 : 0,
                          child: AnimatedRotation(
                            key: ValueKey('tool-activity-chevron-${parsed.id}'),
                            duration: Duration(milliseconds: 160),
                            curve: Curves.easeOutCubic,
                            turns: expanded ? 0.25 : 0,
                            child: Icon(
                              Icons.chevron_right_rounded,
                              size: 17,
                              color: foreground,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: hasDetails && expanded
                  ? Padding(
                      key: ValueKey('tool-activity-details-${parsed.id}'),
                      padding: EdgeInsets.fromLTRB(26, 5, 0, 3),
                      child:
                          widget.detailsContent ??
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: _buildDetails(parsed),
                          ),
                    )
                  : SizedBox.shrink(
                      key: ValueKey(
                        'tool-activity-details-collapsed-${parsed.id}',
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildDetails(ToolPresentationSource parsed) {
    final details = <Widget>[
      if (_hasMetadataDetail(parsed.output))
        _BoundedMetadataDetail(
          key: ValueKey('tool-activity-output-${parsed.id}'),
          label: 'Output',
          payload: parsed.output,
          inputBudget: widget.inputBudget,
          previewRevision: parsed.previewRevision,
        ),
      if (_hasMetadataDetail(parsed.content))
        _BoundedMetadataDetail(
          key: ValueKey('tool-activity-content-${parsed.id}'),
          label: 'Content',
          payload: parsed.content,
          inputBudget: widget.inputBudget,
          previewRevision: parsed.previewRevision,
        ),
      if (_hasMetadataDetail(parsed.input))
        _BoundedMetadataDetail(
          key: ValueKey('tool-activity-input-${parsed.id}'),
          label: 'Input',
          payload: parsed.input,
          inputBudget: widget.inputBudget,
          previewRevision: parsed.previewRevision,
        ),
      if (parsed.locations.isNotEmpty)
        _DetailBlock(
          entry: _DetailEntry('Locations', parsed.locations.join('\n')),
        ),
      if (parsed.kind.isNotEmpty || parsed.id.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              if (parsed.kind.isNotEmpty)
                _ToolMetadataValue(label: 'Kind', value: parsed.kind),
              if (parsed.id.isNotEmpty)
                _ToolMetadataValue(label: 'Call ID', value: parsed.id),
            ],
          ),
        ),
    ];
    return [
      for (var index = 0; index < details.length; index++) ...[
        details[index],
        if (index < details.length - 1) SizedBox(height: 6),
      ],
    ];
  }
}

enum _ToolGroupStatusKind { pending, inProgress, completed, failed, cancelled }

class _ToolMetadataValue extends StatelessWidget {
  const _ToolMetadataValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => SelectableText.rich(
    TextSpan(
      text: '$label  ',
      style: Theme.of(context).textTheme.bodySmall,
      children: [
        TextSpan(
          text: value,
          style: context.ianvsTypography.code.copyWith(fontSize: 12),
        ),
      ],
    ),
  );
}

class _ToolGroupStatusSummary {
  const _ToolGroupStatusSummary({required this.label, required this.color});

  final String label;
  final Color color;

  factory _ToolGroupStatusSummary.from(
    BuildContext context,
    List<ToolPresentationSource> tools,
  ) {
    var pendingCount = 0;
    var inProgressCount = 0;
    var failedCount = 0;
    var cancelledCount = 0;

    for (final tool in tools) {
      switch (_toolGroupStatusKind(tool.status)) {
        case _ToolGroupStatusKind.pending:
          pendingCount += 1;
        case _ToolGroupStatusKind.inProgress:
          inProgressCount += 1;
        case _ToolGroupStatusKind.failed:
          failedCount += 1;
        case _ToolGroupStatusKind.cancelled:
          cancelledCount += 1;
        case _ToolGroupStatusKind.completed:
          break;
      }
    }

    if (pendingCount > 0) {
      return _ToolGroupStatusSummary(
        label: '$pendingCount pending',
        color: ChatTheme.of(context).warning,
      );
    }
    if (inProgressCount > 0) {
      return _ToolGroupStatusSummary(
        label: '$inProgressCount in progress',
        color: ChatTheme.of(context).primaryDark,
      );
    }
    if (failedCount > 0) {
      return _ToolGroupStatusSummary(
        label: '$failedCount failed',
        color: ChatTheme.of(context).danger,
      );
    }
    if (cancelledCount > 0) {
      return _ToolGroupStatusSummary(
        label: '$cancelledCount cancelled',
        color: ChatTheme.of(context).textSecondary,
      );
    }
    return _ToolGroupStatusSummary(
      label: 'completed',
      color: ChatTheme.of(context).success,
    );
  }
}

_ToolGroupStatusKind _toolGroupStatusKind(String status) {
  final normalized = _normalizedStatusToken(status);
  return switch (normalized) {
    'completed' || 'applied' => _ToolGroupStatusKind.completed,
    'in_progress' ||
    'progress' ||
    'running' ||
    'started' => _ToolGroupStatusKind.inProgress,
    'failed' || 'error' || 'rejected' => _ToolGroupStatusKind.failed,
    'cancelled' || 'canceled' => _ToolGroupStatusKind.cancelled,
    _ => _ToolGroupStatusKind.pending,
  };
}

class _ToolHeader extends StatelessWidget {
  const _ToolHeader({required this.parsed, this.compact = false});

  final ToolPresentationSource parsed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (!compact) ...[
          Icon(
            Icons.build_circle_outlined,
            color: ChatTheme.of(context).textSecondary,
            size: 18,
          ),
          SizedBox(width: 7),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Tool',
                style: TextStyle(
                  color: ChatTheme.of(context).textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
              SizedBox(height: 1),
              Text(
                parsed.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ChatTheme.of(context).textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
        SizedBox(width: 8),
        _StatusPill(
          label: parsed.status,
          color: _statusColor(context, parsed.status),
        ),
      ],
    );
  }
}
