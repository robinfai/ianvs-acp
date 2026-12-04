part of 'prompt_input.dart';

class _PromptPermissionCard extends StatelessWidget {
  const _PromptPermissionCard({
    required this.request,
    required this.onAllow,
    required this.onDeny,
    required this.onCancel,
    required this.onSelectOption,
  });

  final ChatPermissionRequest request;
  final VoidCallback? onAllow;
  final VoidCallback? onDeny;
  final VoidCallback? onCancel;
  final ValueChanged<String>? onSelectOption;

  bool _isRejectChoice(ChatPermissionChoice choice) {
    return choice.decision == ChatPermissionDecision.deny;
  }

  bool _canSelectChoice(
    ChatPermissionChoice choice, {
    required bool contextIsComplete,
  }) {
    return contextIsComplete
        ? choice.decision != null
        : choice.explicitDecision == ChatPermissionDecision.deny;
  }

  ChatPermissionChoice? _firstChoiceFor(ChatPermissionDecision decision) {
    for (final choice in request.choices) {
      if (choice.decision == decision) return choice;
    }
    return null;
  }

  ChatPermissionChoice? _firstSingleUseChoiceFor(
    ChatPermissionDecision decision,
  ) {
    for (final choice in request.choices) {
      if (choice.decision == decision && choice.isSingleUse) return choice;
    }
    return null;
  }

  Widget _structuredChoiceButton(
    BuildContext context,
    ChatPermissionChoice choice, {
    required bool contextIsComplete,
  }) {
    final canSelect = _canSelectChoice(
      choice,
      contextIsComplete: contextIsComplete,
    );
    final onPressed = onSelectOption == null || !canSelect
        ? null
        : () => onSelectOption!(choice.optionId);
    if (_isRejectChoice(choice)) {
      return OutlinedButton.icon(
        key: Key('prompt-permission-option-${choice.optionId}'),
        onPressed: onPressed,
        icon: Icon(Icons.block_rounded, size: 15),
        label: Text(choice.name),
        style: OutlinedButton.styleFrom(
          foregroundColor: ChatTheme.of(context).danger,
          backgroundColor: ChatTheme.of(context).surface,
          minimumSize: Size(0, 44),
          padding: EdgeInsets.symmetric(horizontal: 14),
          side: BorderSide(
            color: ChatTheme.of(context).danger.withValues(alpha: 0.3),
          ),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
      );
    }
    if (choice.decision != ChatPermissionDecision.allow) {
      return OutlinedButton(
        key: Key('prompt-permission-option-${choice.optionId}'),
        onPressed: null,
        child: Text(choice.name),
      );
    }
    return FilledButton.icon(
      key: Key('prompt-permission-option-${choice.optionId}'),
      onPressed: onPressed,
      icon: Icon(Icons.check_rounded, size: 15),
      label: Text(choice.name),
      style: FilledButton.styleFrom(
        foregroundColor: IanvsTheme.foregroundFor(
          ChatTheme.of(context).warning,
        ),
        backgroundColor: ChatTheme.of(context).warning,
        minimumSize: Size(0, 44),
        padding: EdgeInsets.symmetric(horizontal: 14),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
  }

  Widget _structuredChoiceMenu(
    BuildContext context,
    List<ChatPermissionChoice> choices, {
    required bool contextIsComplete,
  }) {
    return PopupMenuButton<String>(
      key: Key('prompt-permission-more-choices'),
      tooltip: 'More permission choices',
      enabled: onSelectOption != null,
      onSelected: onSelectOption,
      itemBuilder: (context) => [
        for (final choice in choices)
          PopupMenuItem<String>(
            key: Key('prompt-permission-menu-option-${choice.optionId}'),
            value: choice.optionId,
            enabled: _canSelectChoice(
              choice,
              contextIsComplete: contextIsComplete,
            ),
            child: Text(
              choice.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge!,
            ),
          ),
      ],
      child: Container(
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: ChatTheme.of(context).surface,
          borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
          border: Border.all(color: ChatTheme.of(context).border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.more_horiz_rounded,
              size: 17,
              color: ChatTheme.of(context).textSecondary,
            ),
            SizedBox(width: 6),
            Text('More', style: Theme.of(context).textTheme.labelLarge!),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayContext = permissionDisplayContextForRequest(request);
    final preferredAllow =
        request.singleUseChoiceFor(ChatPermissionDecision.allow) ??
        _firstSingleUseChoiceFor(ChatPermissionDecision.allow);
    final preferredDeny =
        request.singleUseChoiceFor(ChatPermissionDecision.deny) ??
        _firstSingleUseChoiceFor(ChatPermissionDecision.deny) ??
        _firstChoiceFor(ChatPermissionDecision.deny);
    final featuredChoices = <ChatPermissionChoice>[
      ?preferredDeny,
      if (preferredAllow != null && preferredAllow != preferredDeny)
        preferredAllow,
    ];
    final secondaryChoices = request.choices
        .where((choice) => !featuredChoices.contains(choice))
        .toList(growable: false);
    final collapseSecondaryChoices = secondaryChoices.isNotEmpty;
    return ChatDecisionCard(
      key: Key('prompt-permission-card'),
      body: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 4,
            child: ColoredBox(color: ChatTheme.of(context).warning),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 13, 12, 13),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact =
                    constraints.maxWidth < 700 || request.choices.length > 3;
                final details = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: ChatTheme.of(
                          context,
                        ).warning.withValues(alpha: .12),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: ChatTheme.of(
                            context,
                          ).warning.withValues(alpha: .30),
                        ),
                      ),
                      child: Icon(
                        Icons.privacy_tip_rounded,
                        color: ChatTheme.of(context).warning,
                        size: 21,
                      ),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Wrap(
                            spacing: 7,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Tool call approval required',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: ChatTheme.of(context).warning,
                                  fontFamily: Theme.of(
                                    context,
                                  ).textTheme.bodyMedium?.fontFamily,
                                  fontFamilyFallback: Theme.of(
                                    context,
                                  ).textTheme.bodyMedium?.fontFamilyFallback,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0,
                                ),
                              ),
                              Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ChatTheme.of(
                                    context,
                                  ).warning.withValues(alpha: .12),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: ChatTheme.of(
                                      context,
                                    ).warning.withValues(alpha: .30),
                                  ),
                                ),
                                child: Text(
                                  request.displayKind,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: ChatTheme.of(context).warning,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 5),
                          Text(
                            request.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ChatTheme.of(context).textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            request.displayRationale,
                            maxLines: compact ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ChatTheme.of(context).textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0,
                            ),
                          ),
                          if (!displayContext.isComplete ||
                              displayContext.entries.isNotEmpty) ...[
                            SizedBox(height: 8),
                            _PermissionContextView(
                              key: ObjectKey(request),
                              displayContext: displayContext,
                              maxHeight: constraints.maxWidth < 360 ? 96 : 180,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
                final actions = Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  children: [
                    if (request.choices.isNotEmpty)
                      if (collapseSecondaryChoices) ...[
                        ...featuredChoices.map(
                          (choice) => _structuredChoiceButton(
                            context,
                            choice,
                            contextIsComplete: displayContext.isComplete,
                          ),
                        ),
                        if (secondaryChoices.isNotEmpty)
                          _structuredChoiceMenu(
                            context,
                            secondaryChoices,
                            contextIsComplete: displayContext.isComplete,
                          ),
                      ] else
                        ...request.choices.map(
                          (choice) => _structuredChoiceButton(
                            context,
                            choice,
                            contextIsComplete: displayContext.isComplete,
                          ),
                        )
                    else ...[
                      OutlinedButton.icon(
                        onPressed: onDeny,
                        icon: Icon(Icons.block_rounded, size: 15),
                        label: Text(request.denyActionLabel),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: ChatTheme.of(context).danger,
                          backgroundColor: ChatTheme.of(context).surface,
                          minimumSize: Size(0, 44),
                          padding: EdgeInsets.symmetric(horizontal: 14),
                          side: BorderSide(
                            color: ChatTheme.of(
                              context,
                            ).danger.withValues(alpha: 0.3),
                          ),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: displayContext.isComplete ? onAllow : null,
                        icon: Icon(Icons.check_rounded, size: 15),
                        label: Text(request.allowActionLabel),
                        style: FilledButton.styleFrom(
                          foregroundColor: IanvsTheme.foregroundFor(
                            ChatTheme.of(context).warning,
                          ),
                          backgroundColor: ChatTheme.of(context).warning,
                          minimumSize: Size(0, 44),
                          padding: EdgeInsets.symmetric(horizontal: 14),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                      ),
                    ],
                    IconButton(
                      tooltip: 'Cancel permission request',
                      onPressed: onCancel,
                      icon: Icon(Icons.close_rounded, size: 18),
                      color: ChatTheme.of(context).textSecondary,
                      constraints: BoxConstraints.tightFor(
                        width: 44,
                        height: 44,
                      ),
                    ),
                  ],
                );

                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      details,
                      SizedBox(height: 10),
                      SizedBox(width: double.infinity, child: actions),
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: details),
                    SizedBox(width: 12),
                    actions,
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PermissionContextView extends StatefulWidget {
  const _PermissionContextView({
    super.key,
    required this.displayContext,
    required this.maxHeight,
  });

  final PermissionDisplayContext displayContext;
  final double maxHeight;

  @override
  State<_PermissionContextView> createState() => _PermissionContextViewState();
}

class _PermissionContextViewState extends State<_PermissionContextView> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      key: Key('prompt-permission-context'),
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: Scrollbar(
        controller: _scrollController,
        child: SingleChildScrollView(
          key: Key('prompt-permission-context-scroll'),
          controller: _scrollController,
          scrollDirection: Axis.vertical,
          child: widget.displayContext.isComplete
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry in widget.displayContext.entries)
                      Padding(
                        key: Key(
                          'prompt-permission-context-${_permissionContextEntryKey(entry.label)}',
                        ),
                        padding: EdgeInsets.only(bottom: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.label,
                              style: TextStyle(
                                color: ChatTheme.of(context).textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (entry.label.toLowerCase() == 'command')
                              ChatCodePreview(
                                source: entry.value,
                                expanded: true,
                              )
                            else
                              SelectableText(
                                entry.value,
                                style: TextStyle(
                                  color: ChatTheme.of(context).textPrimary,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                )
              : Text(
                  PermissionDisplayContext.incompleteWarning,
                  key: Key('prompt-permission-context-warning'),
                  style: TextStyle(
                    color: ChatTheme.of(context).danger,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }
}

String _permissionContextEntryKey(String label) {
  return switch (label) {
    'Command' => 'command',
    'Working directory' => 'cwd',
    'Path' => 'path',
    'Target' => 'target',
    'Additional details' => 'additional-details',
    _ => throw StateError('Unsupported permission context label: $label'),
  };
}
