part of 'prompt_input.dart';

class _ComposerControlBar extends StatelessWidget {
  const _ComposerControlBar({
    required this.enabled,
    required this.isSending,
    required this.canSend,
    required this.onPickAttachments,
    this.showExecutionPolicy = true,
    required this.promptCapabilities,
    required this.pendingPermissionRequest,
    required this.toolCallExecutionPolicy,
    required this.hasPermissionReviewer,
    required this.onToolCallExecutionPolicyChanged,
    required this.modelOption,
    required this.reasoningEffortOption,
    required this.onModelSelected,
    required this.onReasoningEffortSelected,
    required this.configOptions,
    required this.onConfigOptionSelected,
    required this.onSend,
    required this.onStop,
  });

  final bool enabled;
  final bool isSending;
  final bool canSend;
  final ValueChanged<PromptAttachmentKind>? onPickAttachments;
  final bool showExecutionPolicy;
  final ChatPromptCapabilities? promptCapabilities;
  final ChatPermissionRequest? pendingPermissionRequest;
  final ChatToolCallExecutionPolicy toolCallExecutionPolicy;
  final bool hasPermissionReviewer;
  final ValueChanged<ChatToolCallExecutionPolicy>?
  onToolCallExecutionPolicyChanged;
  final ChatConfigOption? modelOption;
  final ChatConfigOption? reasoningEffortOption;
  final ValueChanged<String>? onModelSelected;
  final ValueChanged<String>? onReasoningEffortSelected;
  final List<ChatConfigOption> configOptions;
  final SessionConfigSelectionCallback? onConfigOptionSelected;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final attach = onPickAttachments == null
        ? SizedBox.shrink()
        : _AttachmentPickerControl(
            enabled: enabled,
            promptCapabilities: promptCapabilities,
            onSelected: onPickAttachments!,
          );
    final policy = !showExecutionPolicy
        ? SizedBox.shrink()
        : _ToolCallPolicySelector(
            value: toolCallExecutionPolicy,
            hasPermissionReviewer: hasPermissionReviewer,
            enabled: enabled && onToolCallExecutionPolicyChanged != null,
            onChanged: onToolCallExecutionPolicyChanged,
          );
    final adaptiveOptions = configOptions
        .where((option) => option.isBooleanOption || option.options.length > 1)
        .toList(growable: false);
    final sessionConfig = pendingPermissionRequest != null
        ? null
        : adaptiveOptions.isNotEmpty
        ? _AdaptiveSessionConfigSelector(
            options: adaptiveOptions,
            enabled: enabled && !isSending && onConfigOptionSelected != null,
            onSelected: onConfigOptionSelected,
          )
        : (modelOption != null && modelOption!.options.isNotEmpty) ||
              (reasoningEffortOption != null &&
                  reasoningEffortOption!.options.isNotEmpty)
        ? _SessionConfigSelectors(
            modelOption: modelOption,
            reasoningEffortOption: reasoningEffortOption,
            enabled: enabled && !isSending,
            onModelSelected: onModelSelected,
            onReasoningEffortSelected: onReasoningEffortSelected,
          )
        : null;
    final action = _PromptActionButton(
      isSending: isSending,
      canSend: canSend,
      onSend: onSend,
      onStop: onStop,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 560) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  attach,
                  SizedBox(width: 2),
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: policy,
                    ),
                  ),
                  SizedBox(width: 8),
                  action,
                ],
              ),
              if (sessionConfig != null) ...[
                SizedBox(height: 6),
                Align(alignment: Alignment.centerRight, child: sessionConfig),
              ],
            ],
          );
        }

        return Row(
          children: [
            attach,
            SizedBox(width: 2),
            Flexible(
              child: Align(alignment: Alignment.centerLeft, child: policy),
            ),
            Spacer(),
            if (sessionConfig != null) ...[
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: sessionConfig,
                ),
              ),
              SizedBox(width: 8),
            ],
            action,
          ],
        );
      },
    );
  }
}

class _ToolCallPolicySelector extends StatelessWidget {
  const _ToolCallPolicySelector({
    required this.value,
    required this.hasPermissionReviewer,
    required this.enabled,
    required this.onChanged,
  });

  final ChatToolCallExecutionPolicy value;
  final bool hasPermissionReviewer;
  final bool enabled;
  final ValueChanged<ChatToolCallExecutionPolicy>? onChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<ChatToolCallExecutionPolicy>(
      tooltip: 'Tool call execution policy',
      enabled: enabled,
      offset: Offset(80, 0),
      constraints: BoxConstraints(minWidth: 240, maxWidth: 280),
      onSelected: onChanged,
      itemBuilder: (context) => [
        for (final policy in ChatToolCallExecutionPolicy.values)
          PopupMenuItem<ChatToolCallExecutionPolicy>(
            value: policy,
            child: _PopupChoiceRow(
              selected: policy == value,
              icon: _policyIcon(policy),
              label: _policyLabel(policy),
              description: _policyDescription(
                policy,
                hasPermissionReviewer: hasPermissionReviewer,
              ),
            ),
          ),
      ],
      child: _ComposerControlButton(
        icon: _policyIcon(value),
        label: _policyLabel(value),
        enabled: enabled,
        emphasized: value == ChatToolCallExecutionPolicy.fullAccess,
      ),
    );
  }
}

class _AdaptiveSessionConfigSelector extends StatefulWidget {
  const _AdaptiveSessionConfigSelector({
    required this.options,
    required this.enabled,
    required this.onSelected,
  });

  final List<ChatConfigOption> options;
  final bool enabled;
  final SessionConfigSelectionCallback? onSelected;

  @override
  State<_AdaptiveSessionConfigSelector> createState() =>
      _AdaptiveSessionConfigSelectorState();
}

class _AdaptiveSessionConfigSelectorState
    extends State<_AdaptiveSessionConfigSelector> {
  final MenuController _menuController = MenuController();
  final OverlayPortalController _advancedOverlayController =
      OverlayPortalController();
  final LayerLink _advancedOverlayLink = LayerLink();
  final GlobalKey _advancedAnchorKey = GlobalKey();
  final Object _advancedTapRegionGroup = Object();
  bool _advancedExpanded = false;
  double? _effortPreviewIndex;

  @override
  Widget build(BuildContext context) {
    final model = _firstOption((option) => option.isModelOption);
    final effort = _firstOption((option) => option.isReasoningEffortOption);
    final fast = _firstOption((option) => option.isFastOption);
    final menuOptions = <ChatConfigOption>[
      for (final option in widget.options)
        if (option.id != model?.id && option.id != effort?.id) option,
    ];
    final labels = <String>[
      if (model != null) model.currentChoiceLabel,
      if (effort != null) effort.currentChoiceLabel,
      if (model == null && effort == null && widget.options.isNotEmpty)
        widget.options.first.currentChoiceLabel,
    ];
    final hasAdvancedControls =
        (effort != null && effort.options.length > 1) || fast != null;

    return CompositedTransformTarget(
      key: _advancedAnchorKey,
      link: _advancedOverlayLink,
      child: TapRegion(
        groupId: _advancedTapRegionGroup,
        child: OverlayPortal(
          controller: _advancedOverlayController,
          overlayChildBuilder: (context) {
            final anchor = _advancedAnchorKey.currentContext
                ?.findRenderObject();
            final screen = MediaQuery.of(context);
            final top = anchor is RenderBox
                ? anchor.localToGlobal(Offset.zero).dy
                : screen.size.height;
            final bottom = top + (anchor is RenderBox ? anchor.size.height : 0);
            final above = math.max(0.0, top - screen.padding.top - 8);
            final below = math.max(
              0.0,
              screen.size.height - screen.viewInsets.bottom - bottom - 8,
            );
            final openAbove = above >= 260 || above >= below;
            return Stack(
              children: [
                CompositedTransformFollower(
                  link: _advancedOverlayLink,
                  showWhenUnlinked: false,
                  targetAnchor: openAbove
                      ? Alignment.topRight
                      : Alignment.bottomRight,
                  followerAnchor: openAbove
                      ? Alignment.bottomRight
                      : Alignment.topRight,
                  offset: Offset(0, openAbove ? -8 : 8),
                  child: TapRegion(
                    key: Key('prompt-session-config-advanced-overlay-region'),
                    groupId: _advancedTapRegionGroup,
                    consumeOutsideTaps: true,
                    onTapOutside: (_) => _closeAdvancedOverlay(),
                    child: Material(
                      type: MaterialType.transparency,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: openAbove ? above : below,
                        ),
                        child: SingleChildScrollView(
                          child: _SessionConfigAdvancedPanel(
                            modelLabel: model == null
                                ? ''
                                : _currentOptionLabel(model),
                            effort: effort,
                            fast: fast,
                            enabled: widget.enabled,
                            effortPreviewIndex: _effortPreviewIndex,
                            onBack: _showPrimaryMenuFromAdvanced,
                            onEffortPreviewChanged: (value) {
                              setState(() => _effortPreviewIndex = value);
                            },
                            onEffortChanged: (value) {
                              if (effort == null || effort.options.isEmpty) {
                                return;
                              }
                              final index = value
                                  .round()
                                  .clamp(0, effort.options.length - 1)
                                  .toInt();
                              widget.onSelected?.call(
                                effort.id,
                                effort.options[index].value,
                              );
                            },
                            onFastToggle: fast == null
                                ? null
                                : () => _toggleFast(fast),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
          child: MenuAnchor(
            controller: _menuController,
            style: _sessionConfigMenuStyle(
              context,
              width: 256,
            ).copyWith(alignment: Alignment.topRight),
            alignmentOffset: Offset(-256, -6),
            onOpen: _closeAdvancedOverlay,
            menuChildren: [
              if (model != null) ...[
                _SessionConfigSubmenuHeader(label: 'Select model'),
                ..._choiceMenuEntries(model),
              ],
              for (final option in menuOptions)
                _configSubmenu(option, buttonWidth: 256),
              if ((model != null || menuOptions.isNotEmpty) &&
                  hasAdvancedControls)
                Divider(height: 9, indent: 10, endIndent: 10),
              if (hasAdvancedControls)
                MenuItemButton(
                  key: Key('prompt-session-config-advanced'),
                  style: _sessionConfigButtonStyle(context, width: 256),
                  trailingIcon: Icon(
                    CupertinoIcons.chevron_up,
                    size: 19,
                    color: ChatTheme.of(context).textTertiary,
                  ),
                  onPressed: widget.enabled
                      ? () {
                          _menuController.close();
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            setState(() {
                              _advancedExpanded = true;
                              _effortPreviewIndex = null;
                            });
                            _advancedOverlayController.show();
                          });
                        }
                      : null,
                  child: _SessionConfigMenuRow(
                    label: effort == null ? 'Advanced' : 'Reasoning',
                    value: effort?.currentChoiceLabel ?? '',
                    width: 196,
                  ),
                ),
            ],
            builder: (context, controller, child) {
              return Tooltip(
                message: 'Agent session configuration',
                child: InkWell(
                  key: Key('prompt-session-config-selector'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: widget.enabled
                      ? () {
                          _closeAdvancedOverlay();
                          if (controller.isOpen) {
                            controller.close();
                          } else {
                            controller.open();
                          }
                        }
                      : null,
                  child: _SessionConfigSummaryButton(
                    label: labels.join(' '),
                    enabled: widget.enabled,
                    fastEnabled: fast?.isFastEnabled == true,
                    expanded: controller.isOpen,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _closeAdvancedOverlay() {
    _advancedOverlayController.hide();
    if (!_advancedExpanded || !mounted) return;
    setState(() {
      _advancedExpanded = false;
      _effortPreviewIndex = null;
    });
  }

  void _showPrimaryMenuFromAdvanced() {
    _closeAdvancedOverlay();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _menuController.open();
    });
  }

  void _toggleFast(ChatConfigOption option) {
    if (option.isBooleanOption) {
      widget.onSelected?.call(option.id, !option.isFastEnabled);
      return;
    }
    final targetLabel = option.isFastEnabled ? 'Standard' : 'Fast';
    for (final choice in option.options) {
      if (_fastChoiceLabel(choice.value, choice.label) == targetLabel) {
        widget.onSelected?.call(option.id, choice.value);
        return;
      }
    }
  }

  Widget _configSubmenu(ChatConfigOption option, {double buttonWidth = 246}) {
    return SubmenuButton(
      key: Key('prompt-session-config-option-${option.id}'),
      submenuIcon: WidgetStatePropertyAll(
        Icon(
          CupertinoIcons.chevron_right,
          size: 12,
          color: ChatTheme.of(context).textTertiary,
        ),
      ),
      style: _sessionConfigButtonStyle(context, width: buttonWidth),
      menuStyle: _sessionConfigMenuStyle(
        context,
        width: option.isModelOption ? 256 : 306,
      ),
      hoverOpenDelay: Duration(milliseconds: 90),
      menuChildren: _choiceMenuEntries(option),
      child: _SessionConfigMenuRow(
        label: _optionLabel(option),
        value: _currentOptionLabel(option),
        width: buttonWidth - 60,
      ),
    );
  }

  ChatConfigOption? _firstOption(bool Function(ChatConfigOption) test) {
    for (final option in widget.options) {
      if (test(option)) return option;
    }
    return null;
  }

  List<Widget> _choiceMenuEntries(ChatConfigOption option) {
    final entries = <Widget>[
      if (!option.isModelOption)
        _SessionConfigSubmenuHeader(label: _optionLabel(option)),
    ];
    if (option.isBooleanOption) {
      for (final value in [false, true]) {
        entries.add(
          MenuItemButton(
            key: Key(
              'prompt-session-config-choice-${option.id}-${value ? 'on' : 'off'}',
            ),
            style: _sessionConfigChoiceButtonStyle(
              context,
              width: option.isFastOption ? 306 : 286,
            ),
            trailingIcon: option.currentBoolValue == value
                ? Icon(
                    Icons.check_rounded,
                    size: 19,
                    color: ChatTheme.of(context).textSecondary,
                  )
                : null,
            onPressed: widget.enabled
                ? () => widget.onSelected?.call(option.id, value)
                : null,
            child: _SessionConfigChoiceLabel(
              label: option.isFastOption
                  ? (value ? 'Fast' : 'Standard')
                  : (value ? 'On' : 'Off'),
              description: option.isFastOption
                  ? (value
                        ? 'Faster responses, uses more quota'
                        : 'Default speed')
                  : (value ? (option.description ?? '') : ''),
            ),
          ),
        );
      }
      return entries;
    }

    for (final choice in option.options) {
      entries.add(
        MenuItemButton(
          key: Key('prompt-session-config-choice-${option.id}-${choice.value}'),
          style: _sessionConfigChoiceButtonStyle(
            context,
            width: option.isModelOption ? 256 : 306,
          ),
          trailingIcon: choice.value == option.currentValue
              ? Icon(
                  CupertinoIcons.check_mark,
                  size: 16,
                  color: ChatTheme.of(context).textSecondary,
                )
              : null,
          onPressed: widget.enabled
              ? () => widget.onSelected?.call(option.id, choice.value)
              : null,
          child: _SessionConfigChoiceLabel(
            label: option.isFastOption
                ? _fastChoiceLabel(choice.value, choice.label)
                : choice.label,
            description:
                choice.description ??
                (choice.groupName == null ? '' : choice.groupName!),
          ),
        ),
      );
    }
    return entries;
  }

  String _optionLabel(ChatConfigOption option) {
    if (option.isReasoningEffortOption) return 'Reasoning';
    if (option.isFastOption) return 'Speed';
    if (option.isModelOption) return 'Model';
    final name = option.name.trim();
    return name.isEmpty ? option.id : name;
  }

  String _currentOptionLabel(ChatConfigOption option) {
    if (option.isFastOption) {
      return option.isFastEnabled ? 'Fast' : 'Standard';
    }
    return option.currentChoiceLabel;
  }

  String _fastChoiceLabel(String value, String label) {
    final normalized = '$value $label'.trim().toLowerCase();
    if (normalized.contains('fast') ||
        normalized.contains('quick') ||
        normalized.contains('turbo') ||
        normalized.contains('on') ||
        normalized.contains('enabled') ||
        normalized.contains('true')) {
      return 'Fast';
    }
    if (normalized.contains('standard') ||
        normalized.contains('normal') ||
        normalized.contains('off') ||
        normalized.contains('disabled') ||
        normalized.contains('false')) {
      return 'Standard';
    }
    return label;
  }
}

class _SessionConfigAdvancedPanel extends StatefulWidget {
  const _SessionConfigAdvancedPanel({
    required this.modelLabel,
    required this.effort,
    required this.fast,
    required this.enabled,
    required this.effortPreviewIndex,
    required this.onBack,
    required this.onEffortPreviewChanged,
    required this.onEffortChanged,
    required this.onFastToggle,
  });

  final String modelLabel;
  final ChatConfigOption? effort;
  final ChatConfigOption? fast;
  final bool enabled;
  final double? effortPreviewIndex;
  final VoidCallback onBack;
  final ValueChanged<double> onEffortPreviewChanged;
  final ValueChanged<double> onEffortChanged;
  final VoidCallback? onFastToggle;

  @override
  State<_SessionConfigAdvancedPanel> createState() =>
      _SessionConfigAdvancedPanelState();
}

class _SessionConfigAdvancedPanelState
    extends State<_SessionConfigAdvancedPanel> {
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final effortChoices = widget.effort?.options ?? <ChatConfigOptionChoice>[];
    final selectedEffortIndex = _selectedEffortIndex(widget.effort);
    final sliderValue =
        (widget.effortPreviewIndex ?? selectedEffortIndex.toDouble())
            .clamp(0, (effortChoices.length - 1).toDouble())
            .toDouble();

    return Container(
      key: Key('prompt-session-config-advanced-panel'),
      width: 248,
      padding: EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surfaceRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ChatTheme.of(context).borderSoft, width: .75),
        boxShadow: [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (_dragging) ...[
                Expanded(
                  child: Text(
                    'More efficient',
                    style: TextStyle(
                      color: ChatTheme.of(context).textTertiary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  'Smarter',
                  style: TextStyle(
                    color: ChatTheme.of(context).textTertiary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ] else ...[
                if (widget.fast != null)
                  IconButton(
                    key: Key('prompt-session-config-advanced-fast-toggle'),
                    tooltip: widget.fast!.isFastEnabled
                        ? 'Use standard speed'
                        : 'Use fast speed',
                    onPressed: widget.enabled ? widget.onFastToggle : null,
                    constraints: BoxConstraints.tightFor(width: 32, height: 32),
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      CupertinoIcons.bolt,
                      size: 18,
                      color: widget.fast!.isFastEnabled
                          ? ChatTheme.of(context).primaryDark
                          : ChatTheme.of(context).textTertiary,
                    ),
                  )
                else
                  SizedBox(width: 32),
                Expanded(
                  child: InkWell(
                    key: Key('prompt-session-config-advanced-collapse'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: widget.enabled ? widget.onBack : null,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                child: Text(
                                  effortChoices.isEmpty
                                      ? 'Advanced'
                                      : effortChoices[sliderValue.round()]
                                            .label,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: ChatTheme.of(context).primaryDark,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              SizedBox(width: 6),
                              Icon(
                                CupertinoIcons.chevron_right,
                                size: 12,
                                color: ChatTheme.of(context).textTertiary,
                              ),
                            ],
                          ),
                          if (widget.modelLabel.isNotEmpty) ...[
                            SizedBox(height: 3),
                            Text(
                              widget.modelLabel,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: ChatTheme.of(context).textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(width: 32),
              ],
            ],
          ),
          if (effortChoices.length > 1) ...[
            SizedBox(height: 2),
            _ReasoningBalanceSlider(
              key: Key('prompt-session-config-advanced-effort-slider'),
              value: sliderValue,
              choiceLabels: effortChoices
                  .map((choice) => choice.label)
                  .toList(growable: false),
              enabled: widget.enabled,
              onChanged: widget.onEffortPreviewChanged,
              onChangeEnd: widget.onEffortChanged,
              onInteractionChanged: (dragging) {
                if (_dragging == dragging) return;
                setState(() => _dragging = dragging);
              },
            ),
          ] else if (widget.fast != null) ...[
            SizedBox(height: 2),
            Row(
              children: [
                Text(
                  'Speed',
                  style: TextStyle(
                    color: ChatTheme.of(context).textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Spacer(),
                Text(
                  widget.fast!.isFastEnabled ? 'Fast' : 'Standard',
                  style: TextStyle(
                    color: ChatTheme.of(context).textTertiary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  int _selectedEffortIndex(ChatConfigOption? option) {
    if (option == null) return 0;
    final index = option.options.indexWhere(
      (choice) => choice.value == option.currentValue,
    );
    return index < 0 ? 0 : index;
  }
}

class _ReasoningBalanceSlider extends StatefulWidget {
  const _ReasoningBalanceSlider({
    super.key,
    required this.value,
    required this.choiceLabels,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onInteractionChanged,
  });

  final double value;
  final List<String> choiceLabels;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final ValueChanged<bool> onInteractionChanged;

  @override
  State<_ReasoningBalanceSlider> createState() =>
      _ReasoningBalanceSliderState();
}

class _ReasoningBalanceSliderState extends State<_ReasoningBalanceSlider>
    with SingleTickerProviderStateMixin {
  late final AnimationController _particleController;
  double? _interactionValue;

  double get _max => (widget.choiceLabels.length - 1).toDouble();

  @override
  void initState() {
    super.initState();
    _particleController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 1800),
    );
    unawaited(_particleController.repeat());
  }

  @override
  void dispose() {
    _particleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value.clamp(0, _max).toDouble();
    final label = widget.choiceLabels[value.round()];
    return Semantics(
      label: 'Reasoning effort',
      value: label,
      hint:
          'Snapped to node ${value.round() + 1} of ${widget.choiceLabels.length}',
      slider: true,
      increasedValue: value < _max
          ? widget.choiceLabels[(value.round() + 1)
                .clamp(0, _max.toInt())
                .toInt()]
          : null,
      decreasedValue: value > 0
          ? widget.choiceLabels[(value.round() - 1)
                .clamp(0, _max.toInt())
                .toInt()]
          : null,
      onIncrease: widget.enabled && value < _max
          ? () => _commit((value + 1).clamp(0, _max).toDouble())
          : null,
      onDecrease: widget.enabled && value > 0
          ? () => _commit((value - 1).clamp(0, _max).toDouble())
          : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: widget.enabled
                ? (details) {
                    final next = _valueForDx(
                      details.localPosition.dx,
                      constraints.maxWidth,
                    );
                    _updateInteraction(next);
                    widget.onChangeEnd(next);
                    _interactionValue = null;
                  }
                : null,
            onHorizontalDragStart: widget.enabled
                ? (details) {
                    widget.onInteractionChanged(true);
                    final next = _valueForDx(
                      details.localPosition.dx,
                      constraints.maxWidth,
                    );
                    _updateInteraction(next);
                  }
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (details) {
                    final next = _valueForDx(
                      details.localPosition.dx,
                      constraints.maxWidth,
                    );
                    _updateInteraction(next);
                  }
                : null,
            onHorizontalDragEnd: widget.enabled
                ? (details) {
                    widget.onInteractionChanged(false);
                    widget.onChangeEnd(
                      (_interactionValue ?? widget.value).roundToDouble(),
                    );
                    _interactionValue = null;
                  }
                : null,
            onHorizontalDragCancel: widget.enabled
                ? () {
                    _interactionValue = null;
                    widget.onInteractionChanged(false);
                  }
                : null,
            child: SizedBox(
              height: 46,
              width: double.infinity,
              child: CustomPaint(
                key: Key('prompt-session-config-advanced-particles'),
                painter: _ReasoningBalanceSliderPainter(
                  theme: ChatTheme.of(context),
                  fraction: _max == 0 ? 0 : value / _max,
                  divisions: widget.choiceLabels.length - 1,
                  particleAnimation: _particleController,
                  enabled: widget.enabled,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  double _valueForDx(double dx, double width) {
    const thumbRadius = 13.0;
    final usableWidth = math.max(width - thumbRadius * 2, 1);
    final fraction = ((dx - thumbRadius) / usableWidth).clamp(0.0, 1.0);
    return (fraction * _max).round().clamp(0, _max.toInt()).toDouble();
  }

  void _updateInteraction(double value) {
    final previousNode = (_interactionValue ?? widget.value).round();
    final nextNode = value.round();
    _interactionValue = value;
    if (previousNode != nextNode) {
      unawaited(HapticFeedback.selectionClick());
    }
    widget.onChanged(value);
  }

  void _commit(double value) {
    widget.onChanged(value);
    widget.onChangeEnd(value);
  }
}

class _ReasoningBalanceSliderPainter extends CustomPainter {
  _ReasoningBalanceSliderPainter({
    required this.fraction,
    required this.theme,
    required this.divisions,
    required this.particleAnimation,
    required this.enabled,
  }) : super(repaint: particleAnimation);

  final double fraction;
  final ChatThemeData theme;
  final int divisions;
  final Animation<double> particleAnimation;
  final bool enabled;

  Color get _trackColor => theme.borderSoft;
  Color get _activeColor => theme.accent;

  @override
  void paint(Canvas canvas, Size size) {
    const trackHeight = 24.0;
    const thumbRadius = 13.0;
    final trackRect = Rect.fromLTWH(
      0,
      (size.height - trackHeight) / 2,
      size.width,
      trackHeight,
    );
    final trackRRect = RRect.fromRectAndRadius(
      trackRect,
      Radius.circular(trackHeight / 2),
    );
    canvas.drawRRect(
      trackRRect,
      Paint()..color = enabled ? _trackColor : theme.primaryMist,
    );

    final thumbCenterX =
        thumbRadius + (size.width - thumbRadius * 2) * fraction;
    canvas.save();
    canvas.clipRRect(trackRRect);
    canvas.drawRect(
      Rect.fromLTRB(
        trackRect.left,
        trackRect.top,
        thumbCenterX,
        trackRect.bottom,
      ),
      Paint()..color = enabled ? _activeColor : theme.border,
    );
    if (enabled && thumbCenterX > 34) {
      _paintParticles(canvas, trackRect, thumbCenterX);
    }
    canvas.restore();

    if (divisions > 1) {
      final tickPaint = Paint()..color = Color(0xFFAAAEB3);
      for (var index = 1; index < divisions; index++) {
        final x =
            thumbRadius + (size.width - thumbRadius * 2) * (index / divisions);
        if (x > thumbCenterX + thumbRadius) {
          canvas.drawCircle(Offset(x, size.height / 2), 2.1, tickPaint);
        }
      }
    }

    final thumbCenter = Offset(thumbCenterX, size.height / 2);
    final thumbPath = Path()
      ..addOval(Rect.fromCircle(center: thumbCenter, radius: thumbRadius));
    canvas.drawShadow(thumbPath, Color(0x33000000), 2, false);
    canvas.drawCircle(
      thumbCenter,
      thumbRadius,
      Paint()..color = enabled ? Colors.white : theme.surface,
    );
    canvas.drawCircle(
      thumbCenter,
      thumbRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Color(0x1F000000),
    );
  }

  void _paintParticles(Canvas canvas, Rect trackRect, double activeEnd) {
    final particlePaint = Paint();
    final usableWidth = math.max(activeEnd - 24, 1);
    for (var index = 0; index < 12; index++) {
      final speed = 0.52 + (index % 4) * 0.13;
      final progress = (particleAnimation.value * speed + index * 0.173) % 1.0;
      final x = 8 + progress * usableWidth;
      final wave = math.sin(
        particleAnimation.value * math.pi * 2 + index * 1.71,
      );
      final y = trackRect.center.dy + wave * 6.2;
      final opacity = (0.35 + 0.55 * math.sin((progress + 0.18) * math.pi))
          .clamp(0.25, 0.9);
      particlePaint.color = Colors.white.withValues(alpha: opacity);
      canvas.drawCircle(
        Offset(x, y),
        index % 3 == 0 ? 1.6 : 1.1,
        particlePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ReasoningBalanceSliderPainter oldDelegate) {
    return oldDelegate.theme.tokens != theme.tokens ||
        oldDelegate.theme.colors != theme.colors ||
        oldDelegate.fraction != fraction ||
        oldDelegate.divisions != divisions ||
        oldDelegate.particleAnimation != particleAnimation ||
        oldDelegate.enabled != enabled;
  }
}

class _SessionConfigMenuRow extends StatelessWidget {
  const _SessionConfigMenuRow({
    required this.label,
    required this.value,
    this.width = 186,
  });

  final String label;
  final String value;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: ChatTheme.of(context).textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w400,
                letterSpacing: 0,
              ),
            ),
          ),
          if (value.isNotEmpty) ...[
            SizedBox(width: 10),
            Flexible(
              child: Text(
                value,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(
                  color: ChatTheme.of(context).textTertiary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SessionConfigSubmenuHeader extends StatelessWidget {
  const _SessionConfigSubmenuHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Text(
        label,
        style: TextStyle(
          color: ChatTheme.of(context).textTertiary,
          fontSize: 12,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

class _SessionConfigChoiceLabel extends StatelessWidget {
  const _SessionConfigChoiceLabel({
    required this.label,
    required this.description,
  });

  final String label;
  final String description;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 198,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ChatTheme.of(context).textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w400,
              letterSpacing: 0,
            ),
          ),
          if (description.trim().isNotEmpty)
            Text(
              description.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: ChatTheme.of(context).textTertiary,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                height: 1.3,
                letterSpacing: 0,
              ),
            ),
        ],
      ),
    );
  }
}

class _SessionConfigSummaryButton extends StatelessWidget {
  const _SessionConfigSummaryButton({
    required this.label,
    required this.enabled,
    required this.fastEnabled,
    required this.expanded,
  });

  final String label;
  final bool enabled;
  final bool fastEnabled;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final color = enabled
        ? ChatTheme.of(context).textPrimary
        : ChatTheme.of(context).textTertiary;
    return Container(
      height: 28,
      constraints: BoxConstraints(minWidth: 150, maxWidth: 228),
      padding: EdgeInsets.symmetric(horizontal: 11),
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surfaceMuted,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (fastEnabled) ...[
            Icon(CupertinoIcons.bolt, color: color, size: 15),
            SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w400,
                letterSpacing: 0,
              ),
            ),
          ),
          SizedBox(width: 5),
          Icon(
            expanded ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
            color: ChatTheme.of(context).textSecondary,
            size: 13,
          ),
        ],
      ),
    );
  }
}

MenuStyle _sessionConfigMenuStyle(
  BuildContext context, {
  required double width,
}) {
  return MenuStyle(
    backgroundColor: WidgetStatePropertyAll(
      ChatTheme.of(context).surfaceRaised,
    ),
    surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
    shadowColor: WidgetStatePropertyAll(Color(0x18000000)),
    elevation: WidgetStatePropertyAll(10),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 6, vertical: 7),
    ),
    minimumSize: WidgetStatePropertyAll(Size(width, 0)),
    maximumSize: WidgetStatePropertyAll(Size(width, 560)),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: ChatTheme.of(context).borderSoft, width: .75),
      ),
    ),
  );
}

ButtonStyle _sessionConfigButtonStyle(
  BuildContext context, {
  required double width,
}) {
  return ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(width - 12, 36)),
    maximumSize: WidgetStatePropertyAll(Size(width - 12, 36)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    foregroundColor: WidgetStatePropertyAll(ChatTheme.of(context).textPrimary),
  );
}

ButtonStyle _sessionConfigChoiceButtonStyle(
  BuildContext context, {
  required double width,
}) {
  return ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(width - 12, 28)),
    maximumSize: WidgetStatePropertyAll(Size(width - 12, 56)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    foregroundColor: WidgetStatePropertyAll(ChatTheme.of(context).textPrimary),
  );
}

class _SessionConfigSelectors extends StatelessWidget {
  const _SessionConfigSelectors({
    required this.modelOption,
    required this.reasoningEffortOption,
    required this.enabled,
    required this.onModelSelected,
    required this.onReasoningEffortSelected,
  });

  final ChatConfigOption? modelOption;
  final ChatConfigOption? reasoningEffortOption;
  final bool enabled;
  final ValueChanged<String>? onModelSelected;
  final ValueChanged<String>? onReasoningEffortSelected;

  @override
  Widget build(BuildContext context) {
    final hasModelChoices =
        modelOption != null && modelOption!.options.isNotEmpty;
    final hasEffortChoices =
        reasoningEffortOption != null &&
        reasoningEffortOption!.options.isNotEmpty;
    final modelEnabled = enabled && hasModelChoices && onModelSelected != null;
    final effortEnabled =
        enabled && hasEffortChoices && onReasoningEffortSelected != null;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      children: [
        if (hasModelChoices)
          _SessionConfigDropdown(
            key: Key('prompt-model-selector'),
            tooltip: 'Select model',
            icon: Icons.memory_rounded,
            option: modelOption!,
            enabled: modelEnabled,
            includeChoiceGroup: true,
            onSelected: onModelSelected,
          ),
        if (hasEffortChoices)
          _SessionConfigDropdown(
            key: Key('prompt-reasoning-effort-selector'),
            tooltip: 'Select reasoning effort',
            icon: Icons.psychology_alt_rounded,
            option: reasoningEffortOption!,
            enabled: effortEnabled,
            onSelected: onReasoningEffortSelected,
          ),
      ],
    );
  }
}

class _SessionConfigDropdown extends StatelessWidget {
  const _SessionConfigDropdown({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.option,
    required this.enabled,
    required this.onSelected,
    this.includeChoiceGroup = false,
  });

  final String tooltip;
  final IconData icon;
  final ChatConfigOption option;
  final bool enabled;
  final ValueChanged<String>? onSelected;
  final bool includeChoiceGroup;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: tooltip,
      enabled: enabled,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final choice in option.options)
          PopupMenuItem<String>(
            value: choice.value,
            child: _PopupChoiceRow(
              selected: choice.value == option.currentValue,
              icon: icon,
              label: includeChoiceGroup && choice.groupName != null
                  ? '${choice.groupName} · ${choice.label}'
                  : choice.label,
              description: choice.description ?? '',
            ),
          ),
      ],
      child: _ComposerControlButton(
        icon: icon,
        label: option.currentChoiceLabel,
        enabled: enabled,
      ),
    );
  }
}

class _ComposerControlButton extends StatelessWidget {
  const _ComposerControlButton({
    required this.icon,
    required this.label,
    required this.enabled,
    this.emphasized = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final color = !enabled
        ? ChatTheme.of(context).textTertiary
        : emphasized
        ? ChatTheme.of(context).danger
        : ChatTheme.of(context).primaryDark;
    final background = emphasized
        ? ChatTheme.of(context).danger.withValues(alpha: 0.08)
        : Colors.transparent;
    final borderColor = emphasized
        ? ChatTheme.of(context).danger.withValues(alpha: 0.3)
        : Colors.transparent;
    return Container(
      height: 30,
      constraints: BoxConstraints(maxWidth: 190),
      padding: EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: enabled ? borderColor : ChatTheme.of(context).border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 15),
          SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                letterSpacing: 0,
              ),
            ),
          ),
          SizedBox(width: 3),
          Icon(CupertinoIcons.chevron_down, color: color, size: 16),
        ],
      ),
    );
  }
}

class _PopupChoiceRow extends StatelessWidget {
  const _PopupChoiceRow({
    required this.selected,
    required this.icon,
    required this.label,
    required this.description,
  });

  final bool selected;
  final IconData icon;
  final String label;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          selected ? Icons.check_circle_rounded : icon,
          size: 17,
          color: selected
              ? ChatTheme.of(context).success
              : ChatTheme.of(context).primaryDark,
        ),
        SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ChatTheme.of(context).textPrimary,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
              if (description.isNotEmpty)
                Text(
                  description,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ChatTheme.of(context).textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
