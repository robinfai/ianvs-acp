import 'chat_decision_card.dart';
import 'chat_code_preview.dart';
import '../../chat_strings.dart';
import '../../chat_composer_controller.dart';
import 'package:ianvs_agent_core/chat_submission.dart';
import '../../chat_theme.dart';
import 'dart:async';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:ianvs_design/ianvs_design.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'package:ianvs_agent_core/models/chat_capabilities.dart';
import 'package:ianvs_agent_core/models/chat_input_budget.dart';
import 'package:ianvs_agent_core/models/chat_permission_request.dart';
import 'package:ianvs_agent_core/models/chat_session_settings.dart';
import 'package:ianvs_agent_core/models/prompt_attachment.dart';
export 'package:ianvs_agent_core/models/prompt_attachment.dart'
    show PromptAttachmentKind;
import '../../platform/chat_platform.dart';
export '../../platform/chat_platform.dart' show readDroppedImageAttachment;
import '../../platform/prompt_image_clipboard.dart';
export '../../platform/prompt_image_clipboard.dart' show emptyClipboardImage;
import 'package:ianvs_agent_core/models/chat_message.dart';
import 'package:ianvs_agent_core/models/permission_context.dart';
import '../bounded_metadata_preview.dart';
import 'accessible_text_field.dart';

part 'prompt_permission_card.dart';
part 'prompt_composer_controls.dart';
part 'prompt_command_suggestions.dart';
part 'prompt_attachments.dart';

typedef PromptSendCallback =
    void Function(String text, List<PromptAttachment> attachments);
typedef PromptAttachmentPicker = Future<List<PromptAttachment>> Function();
typedef PromptAttachmentKindPicker =
    Future<List<PromptAttachment>> Function(PromptAttachmentKind kind);
typedef PromptImageClipboardReader = Future<PromptAttachment?> Function();
typedef PromptDroppedImageReader =
    Future<PromptAttachment?> Function(PromptAttachment attachment);
typedef SessionConfigSelectionCallback =
    void Function(String configId, Object value);

bool _samePromptHistory(List<String> left, List<String> right) {
  if (identical(left, right)) return true;
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index += 1) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

class PromptAttachmentController {
  _PromptInputState? _state;
  Future<void> _pendingIngress = Future<void>.value();

  bool get isAttached => _state != null;
  Future<void> get pendingIngress => _pendingIngress;

  void _attach(_PromptInputState state) {
    _state = state;
  }

  void _detach(_PromptInputState state) {
    if (identical(_state, state)) _state = null;
  }

  void setDragging(bool value) {
    _state?._setExternalAttachmentDragging(value);
  }

  Future<void> addDroppedItems(
    List<DropItem> items, {
    bool inlineImages = false,
  }) {
    final state = _state;
    final operation = state == null
        ? Future<void>.value()
        : state._attachDroppedItems(items, inlineImages: inlineImages);
    _pendingIngress = operation;
    return operation;
  }
}

class PromptInput extends StatefulWidget {
  /// Layout-only mode. The host owns its editor subtree, focus, input methods,
  /// history, submission, stopping and every action. No controller is created.
  const factory PromptInput.hosted({
    Key? key,
    required Widget editor,
    required Widget actions,
    Widget? header,
    Widget? contextStrip,
    Widget? footer,
    EdgeInsetsGeometry padding,
  }) = _HostedPromptInput;

  const PromptInput({
    super.key,
    this.header,
    this.contextStrip,
    this.footer,
    this.agentName = 'Codex',
    this.enabled = true,
    required this.isSending,
    this.promptAppearsStalled = false,
    this.onSend,
    this.onSubmit,
    this.composerController,
    this.sessionIdentity,
    required this.onStop,
    this.showAttachmentControl = true,
    this.showExecutionPolicy = true,
    this.canQueueWhileSending = true,
    this.availableCommands = const <Map<String, Object?>>[],
    this.availableCommandsRevision = 0,
    this.promptCapabilities,
    this.pendingPermissionRequest,
    this.onAllowPermission,
    this.onDenyPermission,
    this.onCancelPermission,
    this.onSelectPermissionOption,
    this.toolCallExecutionPolicy =
        ChatToolCallExecutionPolicy.defaultPermissions,
    this.hasPermissionReviewer = false,
    this.onToolCallExecutionPolicyChanged,
    this.modelOption,
    this.reasoningEffortOption,
    this.onModelSelected,
    this.onReasoningEffortSelected,
    this.configOptions = const <ChatConfigOption>[],
    this.onConfigOptionSelected,
    this.pickAttachments,
    this.pickAttachmentsForKind,
    this.attachmentController,
    this.readClipboardImage = emptyClipboardImage,
    this.readDroppedImage = readDroppedImageAttachment,
    this.workspaceRoots = const <String>[],
    this.imageAttachmentLimitation,
    this.promptHistory = const <String>[],
    this.queuedPrompts = const <ChatQueuedPrompt>[],
    this.onGuideQueuedPrompt,
    this.onRemoveQueuedPrompt,
    this.onClearQueuedPrompts,
    this.onReorderQueuedPrompt,
    this.inputBudget = const ChatInputBudget(),
  }) : assert(onSend != null || onSubmit != null);

  final Widget? header;
  final Widget? contextStrip;
  final Widget? footer;
  final bool canQueueWhileSending;
  final bool showAttachmentControl;
  final bool showExecutionPolicy;
  final String agentName;
  final bool enabled;
  final bool isSending;
  final bool promptAppearsStalled;
  final PromptSendCallback? onSend;
  final Future<ChatSubmitResult> Function(ChatSubmission)? onSubmit;
  final ChatComposerController? composerController;
  final Object? sessionIdentity;
  final VoidCallback onStop;
  final List<Map<String, Object?>> availableCommands;
  final int availableCommandsRevision;
  final ChatPromptCapabilities? promptCapabilities;
  final ChatPermissionRequest? pendingPermissionRequest;
  final VoidCallback? onAllowPermission;
  final VoidCallback? onDenyPermission;
  final VoidCallback? onCancelPermission;
  final ValueChanged<String>? onSelectPermissionOption;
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
  final PromptAttachmentPicker? pickAttachments;
  final PromptAttachmentKindPicker? pickAttachmentsForKind;
  final PromptAttachmentController? attachmentController;
  final PromptImageClipboardReader readClipboardImage;
  final PromptDroppedImageReader readDroppedImage;
  final List<String> workspaceRoots;
  final String? imageAttachmentLimitation;
  final List<String> promptHistory;
  final List<ChatQueuedPrompt> queuedPrompts;
  final ValueChanged<int>? onGuideQueuedPrompt;
  final ValueChanged<int>? onRemoveQueuedPrompt;
  final VoidCallback? onClearQueuedPrompts;
  final void Function(int oldIndex, int newIndex)? onReorderQueuedPrompt;
  final ChatInputBudget inputBudget;

  @override
  State<PromptInput> createState() => _PromptInputState();
}

class _PromptInputState extends State<PromptInput> {
  late ChatComposerController _draft;
  TextEditingController get _controller => _draft.editingController;
  Object get _sessionIdentity => widget.sessionIdentity ?? this;
  int _clearGeneration = 0;
  String _lastDraftText = "";
  String? _pendingSubmission;
  static int _nextSubmission = 0;
  final List<PromptAttachment> _attachments = <PromptAttachment>[];
  int? _historyIndex;
  bool _isDraggingAttachments = false;
  String? _commandQuery;
  List<_CommandSearchEntry> _commandSearchEntries = <_CommandSearchEntry>[];
  LinkedHashMap<_CommandSearchEntry, BoundedMetadataPreview?>
  _commandParameterPreviewMemo =
      LinkedHashMap<_CommandSearchEntry, BoundedMetadataPreview?>();

  @override
  void initState() {
    super.initState();
    _attachDraft();
    widget.attachmentController?._attach(this);
    widget.inputBudget.validate();
    _commandQuery = _scanBoundedCommandQuery(
      _controller.text,
      budget: widget.inputBudget,
    );
    _rebuildCommandSearchEntries();
  }

  void _attachDraft() {
    _draft = widget.composerController ?? ChatComposerController();
    _draft.bindSession(_sessionIdentity);
    _clearGeneration = _draft.clearGeneration;
    _lastDraftText = _draft.text;
    _draft.addListener(_handleDraftChanged);
  }

  void _handleDraftChanged() {
    if (!mounted) return;
    if (_lastDraftText != _draft.text) {
      _lastDraftText = _draft.text;
      _historyIndex = null;
    }
    if (_clearGeneration != _draft.clearGeneration) {
      _clearGeneration = _draft.clearGeneration;
      _attachments.clear();
      _historyIndex = null;
    }
    _commandQuery = _scanBoundedCommandQuery(
      _controller.text,
      budget: widget.inputBudget,
    );
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant PromptInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.composerController, widget.composerController)) {
      _draft.removeListener(_handleDraftChanged);
      if (oldWidget.composerController == null) _draft.dispose();
      _attachments.clear();
      _historyIndex = null;
      _pendingSubmission = null;
      _attachDraft();
    } else if (oldWidget.sessionIdentity != widget.sessionIdentity) {
      _pendingSubmission = null;
      _draft.bindSession(_sessionIdentity);
    }
    if (!identical(
      widget.attachmentController,
      oldWidget.attachmentController,
    )) {
      oldWidget.attachmentController?._detach(this);
      widget.attachmentController?._attach(this);
    }
    widget.inputBudget.validate();
    if (!identical(widget.inputBudget, oldWidget.inputBudget)) {
      _commandQuery = _scanBoundedCommandQuery(
        _controller.text,
        budget: widget.inputBudget,
      );
    }
    if (!identical(widget.availableCommands, oldWidget.availableCommands) ||
        widget.availableCommandsRevision !=
            oldWidget.availableCommandsRevision ||
        !identical(widget.inputBudget, oldWidget.inputBudget)) {
      _rebuildCommandSearchEntries();
    }
    if (!widget.enabled && _isDraggingAttachments) {
      _isDraggingAttachments = false;
    }
    if (oldWidget.promptCapabilities?.image == true &&
        widget.promptCapabilities?.image != true) {
      final removedInlineImages = _attachments
          .where((attachment) => attachment.isInline && attachment.isImage)
          .length;
      if (removedInlineImages > 0) {
        _attachments.removeWhere(
          (attachment) => attachment.isInline && attachment.isImage,
        );
        _draft.markDraftChanged();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'The selected model does not accept inline images. '
                'Reattach the image as a file to share its path.',
              ),
            ),
          );
        });
      }
    }
    if (!_samePromptHistory(oldWidget.promptHistory, widget.promptHistory)) {
      _historyIndex = null;
    }
  }

  bool get _canSend =>
      _pendingSubmission == null &&
      (_controller.text.trim().isNotEmpty || _attachments.isNotEmpty) &&
      widget.enabled &&
      (!widget.isSending || widget.canQueueWhileSending);

  List<_CommandSearchEntry> get _commandSuggestions {
    if (!widget.enabled || _commandSearchEntries.isEmpty) {
      return <_CommandSearchEntry>[];
    }
    final query = _commandQuery;
    if (query == null) return <_CommandSearchEntry>[];
    return _commandSearchEntries
        .where((entry) {
          if (query.isEmpty) return true;
          return entry.lowerName.contains(query) ||
              entry.lowerDescription.contains(query);
        })
        .take(5)
        .toList(growable: false);
  }

  void _rebuildCommandSearchEntries() {
    const maxSearchEntries = 1024;
    try {
      final commands = widget.availableCommands;
      final sourceLength = commands.length;
      final length = sourceLength < maxSearchEntries
          ? sourceLength
          : maxSearchEntries;
      final entries = <_CommandSearchEntry>[];
      for (var index = 0; index < length; index += 1) {
        final command = commands[index];
        final name = _commandString(command, 'name');
        final description = _commandString(command, 'description');
        final invocation = _commandInvocationFromName(name);
        if (invocation.isEmpty) continue;
        final lowerName = invocation.substring(1).toLowerCase();
        final entry = _CommandSearchEntry(
          command: command,
          invocation: invocation,
          lowerName: lowerName,
          lowerDescription: description.toLowerCase(),
          description: description,
        );
        entries.add(entry);
      }
      _commandSearchEntries = List<_CommandSearchEntry>.unmodifiable(entries);
      _commandParameterPreviewMemo =
          LinkedHashMap<_CommandSearchEntry, BoundedMetadataPreview?>();
    } on Object {
      _clearCommandSearchCache();
    }
  }

  void _clearCommandSearchCache() {
    _commandSearchEntries = <_CommandSearchEntry>[];
    _commandParameterPreviewMemo =
        LinkedHashMap<_CommandSearchEntry, BoundedMetadataPreview?>();
  }

  Map<_CommandSearchEntry, BoundedMetadataPreview?> _parameterPreviewsFor(
    List<_CommandSearchEntry> entries,
  ) {
    const maxMemoEntries = 5;
    final visible = <_CommandSearchEntry, BoundedMetadataPreview?>{};
    for (final entry in entries) {
      final BoundedMetadataPreview? preview;
      if (_commandParameterPreviewMemo.containsKey(entry)) {
        preview = _commandParameterPreviewMemo.remove(entry);
      } else {
        BoundedMetadataPreview? built;
        try {
          final parameters =
              entry.command['input'] ?? entry.command['parameters'];
          if (parameters != null) {
            built = writeBoundedMetadataPreview(
              parameters,
              budget: widget.inputBudget,
            );
          }
        } on Object {
          built = null;
        }
        preview = built;
        if (_commandParameterPreviewMemo.length >= maxMemoEntries) {
          _commandParameterPreviewMemo.remove(
            _commandParameterPreviewMemo.keys.first,
          );
        }
      }
      _commandParameterPreviewMemo[entry] = preview;
      visible[entry] = preview;
    }
    return Map<_CommandSearchEntry, BoundedMetadataPreview?>.unmodifiable(
      visible,
    );
  }

  @override
  void dispose() {
    widget.attachmentController?._detach(this);
    _draft.removeListener(_handleDraftChanged);
    if (widget.composerController == null) _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final commandSuggestions = _commandSuggestions;
      final commandParameterPreviews = _parameterPreviewsFor(
        commandSuggestions,
      );
      final pendingPermissionRequest = widget.pendingPermissionRequest;
      final maximumContentHeight = constraints.hasBoundedHeight
          ? math.max(0.0, math.min(520.0, constraints.maxHeight - 26))
          : 520.0;
      final horizontalPadding = constraints.maxWidth < 600 ? 12.0 : 20.0;
      return Container(
        color: ChatTheme.of(context).surface,
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          8,
          horizontalPadding,
          18,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: ChatTheme.of(context).contentMaxWidth,
              maxHeight: maximumContentHeight,
            ),
            child: SingleChildScrollView(
              key: Key('prompt-input-overflow-scroll'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.header != null) widget.header!,
                  if (widget.contextStrip != null) widget.contextStrip!,
                  if (widget.promptAppearsStalled) ...[
                    _PromptIdleWarning(onStop: widget.onStop),
                    SizedBox(height: 8),
                  ],
                  if (widget.queuedPrompts.isNotEmpty) ...[
                    _PromptQueueTray(
                      prompts: widget.queuedPrompts,
                      onGuide: widget.onGuideQueuedPrompt,
                      onRemove: widget.onRemoveQueuedPrompt,
                      onClear: widget.onClearQueuedPrompts,
                      onReorder: widget.onReorderQueuedPrompt,
                    ),
                    SizedBox(height: 8),
                  ],
                  CallbackShortcuts(
                    bindings:
                        widget.promptCapabilities?.image == true &&
                            widget.enabled
                        ? <ShortcutActivator, VoidCallback>{
                            SingleActivator(
                              LogicalKeyboardKey.keyV,
                              meta: true,
                            ): () =>
                                unawaited(_pasteClipboardImageOrText()),
                            SingleActivator(
                              LogicalKeyboardKey.keyV,
                              control: true,
                            ): () =>
                                unawaited(_pasteClipboardImageOrText()),
                          }
                        : <ShortcutActivator, VoidCallback>{},
                    child: DropTarget(
                      key: Key('prompt-input-drop-target'),
                      enable:
                          widget.attachmentController == null && widget.enabled,
                      onDragEntered: _handleAttachmentDragEntered,
                      onDragExited: _handleAttachmentDragExited,
                      onDragDone: _handleAttachmentDrop,
                      child: AnimatedContainer(
                        key: Key('prompt-input-surface'),
                        duration: Duration(milliseconds: 120),
                        constraints: BoxConstraints(minHeight: 112),
                        decoration: _promptSurfaceDecoration(
                          context,
                          _isDraggingAttachments,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_isDraggingAttachments)
                                  _AttachmentDropIndicator(
                                    kinds: _availableAttachmentKinds(
                                      widget.promptCapabilities,
                                    ),
                                  ),
                                if (pendingPermissionRequest != null)
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(8, 8, 8, 6),
                                    child: _PromptPermissionCard(
                                      request: pendingPermissionRequest,
                                      onAllow: widget.onAllowPermission,
                                      onDeny: widget.onDenyPermission,
                                      onCancel: widget.onCancelPermission,
                                      onSelectOption:
                                          widget.onSelectPermissionOption,
                                    ),
                                  ),
                                if (commandSuggestions.isNotEmpty)
                                  _CommandSuggestionPanel(
                                    entries: commandSuggestions,
                                    parameterPreviews: commandParameterPreviews,
                                    onSelect: _insertCommand,
                                  ),
                                if (_attachments.isNotEmpty)
                                  _AttachmentTray(
                                    attachments: _attachments,
                                    promptCapabilities:
                                        widget.promptCapabilities,
                                    onRemove: _removeAttachment,
                                  ),
                                if (_attachments.any(
                                      (attachment) => attachment.isImage,
                                    ) &&
                                    widget.imageAttachmentLimitation != null)
                                  _ImageAttachmentLimitationNotice(
                                    message: widget.imageAttachmentLimitation!,
                                  ),
                                AccessibleTextField(
                                  label:
                                      'Prompt message for ${widget.agentName}',
                                  description:
                                      'Write a prompt to ${widget.agentName}',
                                  controller: _controller,
                                  focusNode: _draft.focusNode,
                                  enabled:
                                      widget.enabled ||
                                      _pendingSubmission != null,
                                  multiline: true,
                                  onChanged: _handlePromptChanged,
                                  builder: (focusNode) => Focus(
                                    canRequestFocus: false,
                                    skipTraversal: true,
                                    onKeyEvent: _handlePromptKeyEvent,
                                    child: TextField(
                                      controller: _controller,
                                      focusNode: focusNode,
                                      minLines: 1,
                                      maxLines: 6,
                                      keyboardType: TextInputType.multiline,
                                      enabled:
                                          widget.enabled ||
                                          _pendingSubmission != null,
                                      onChanged: _handlePromptChanged,
                                      style: TextStyle(
                                        color: ChatTheme.of(
                                          context,
                                        ).textPrimary,
                                        fontSize: 15,
                                        height: 1.48,
                                      ),
                                      decoration: InputDecoration(
                                        hint: ExcludeSemantics(
                                          child: Text(
                                            ChatStrings.of(context)?.promptHint(
                                                  widget.agentName,
                                                ) ??
                                                '发送消息给 ${widget.agentName}',
                                            style: TextStyle(
                                              color: ChatTheme.of(
                                                context,
                                              ).textTertiary,
                                              fontSize: 15,
                                              fontWeight: FontWeight.w400,
                                            ),
                                          ),
                                        ),
                                        filled: false,
                                        isCollapsed: true,
                                        contentPadding: EdgeInsets.fromLTRB(
                                          15,
                                          14,
                                          15,
                                          16,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        disabledBorder: InputBorder.none,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Padding(
                              padding: EdgeInsets.fromLTRB(10, 0, 10, 10),
                              child: _ComposerControlBar(
                                enabled: widget.enabled,
                                isSending: widget.isSending,
                                canSend: _canSend,
                                onPickAttachments: widget.showAttachmentControl
                                    ? _pickAttachments
                                    : null,
                                showExecutionPolicy: widget.showExecutionPolicy,
                                promptCapabilities: widget.promptCapabilities,
                                pendingPermissionRequest:
                                    pendingPermissionRequest,
                                toolCallExecutionPolicy:
                                    widget.toolCallExecutionPolicy,
                                hasPermissionReviewer:
                                    widget.hasPermissionReviewer,
                                onToolCallExecutionPolicyChanged:
                                    widget.onToolCallExecutionPolicyChanged,
                                modelOption: widget.modelOption,
                                reasoningEffortOption:
                                    widget.reasoningEffortOption,
                                onModelSelected: widget.onModelSelected,
                                onReasoningEffortSelected:
                                    widget.onReasoningEffortSelected,
                                configOptions: widget.configOptions,
                                onConfigOptionSelected:
                                    widget.onConfigOptionSelected,
                                onSend: _submit,
                                onStop: widget.onStop,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (widget.footer != null) widget.footer!,
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  KeyEventResult _handlePromptKeyEvent(FocusNode node, KeyEvent event) {
    if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
        _handleHistoryKey(event)) {
      return KeyEventResult.handled;
    }
    final composing = _controller.value.composing;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.enter ||
        HardwareKeyboard.instance.isShiftPressed ||
        (composing.isValid && !composing.isCollapsed)) {
      return KeyEventResult.ignored;
    }
    unawaited(_submit());
    return KeyEventResult.handled;
  }

  Future<void> _submit() async {
    if (!_canSend) return;
    final submit = widget.onSubmit;
    if (submit == null) {
      // Legacy void callback retains its original immediate-clear semantics.
      widget.onSend!(_controller.text, List.unmodifiable(_attachments));
      _draft.clear();
      return;
    }
    final draft = _draft;
    final submission = ChatSubmission(
      id: 'chat-${DateTime.now().microsecondsSinceEpoch}-${_nextSubmission++}',
      sessionIdentity: _sessionIdentity,
      draftRevision: draft.revision,
      text: draft.text,
      attachments: _attachments,
    );
    setState(() => _pendingSubmission = submission.id);
    ChatSubmitResult result;
    try {
      result = await submit(submission);
    } catch (error) {
      result = ChatSubmitResult.rejected('$error');
    }
    if (!mounted ||
        _pendingSubmission != submission.id ||
        !identical(draft, _draft) ||
        _sessionIdentity != submission.sessionIdentity) {
      return;
    }
    setState(() => _pendingSubmission = null);
    if (result.isAccepted) {
      if (draft.revision == submission.draftRevision) draft.clear();
    } else {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(result.message!)));
    }
  }

  void _insertCommand(_CommandSearchEntry entry) {
    final text = '${entry.invocation} ';
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _commandQuery = null;
    setState(() {});
  }

  void _handlePromptChanged(String value) {
    _historyIndex = null;
    _commandQuery = _scanBoundedCommandQuery(value, budget: widget.inputBudget);
    setState(() {});
  }

  bool _handleHistoryKey(KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowUp &&
        key != LogicalKeyboardKey.arrowDown) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed) {
      return false;
    }
    final composing = _controller.value.composing;
    if (composing.isValid && !composing.isCollapsed) return false;

    final history = widget.promptHistory;
    if (history.isEmpty) return false;
    if (!_isAtHistoryBoundary(moveUp: key == LogicalKeyboardKey.arrowUp)) {
      return false;
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      final current = _historyIndex;
      _historyIndex = current == null
          ? history.length - 1
          : math.max(0, current - 1);
      _showHistoryText(history[_historyIndex!]);
      return true;
    }

    final current = _historyIndex;
    if (current == null) return false;
    if (current >= history.length - 1) {
      _historyIndex = null;
      _showHistoryText('');
      return true;
    }
    _historyIndex = current + 1;
    _showHistoryText(history[_historyIndex!]);
    return true;
  }

  bool _isAtHistoryBoundary({required bool moveUp}) {
    final value = _controller.value;
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed) return false;
    final caret = selection.extentOffset;
    if (moveUp) {
      return !value.text.substring(0, caret).contains('\n');
    }
    return !value.text.substring(caret).contains('\n');
  }

  void _showHistoryText(String text) {
    final historyIndex = _historyIndex;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _historyIndex = historyIndex;
    _commandQuery = _scanBoundedCommandQuery(text, budget: widget.inputBudget);
    setState(() {});
  }

  Future<void> _pickAttachments(PromptAttachmentKind kind) async {
    try {
      final selected = await switch (widget.pickAttachmentsForKind) {
        final picker? => picker(kind),
        null => switch (widget.pickAttachments) {
          final picker? => picker(),
          null => ChatPlatformScope.of(context).pickAttachments(kind),
        },
      };
      if (!mounted || !widget.enabled || selected.isEmpty) {
        return;
      }
      final prepared = await _prepareAttachments(
        selected,
        inlineImages: kind == PromptAttachmentKind.image,
      );
      if (!mounted || !widget.enabled) return;
      _addAttachments(prepared);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not attach file: $error')));
    }
  }

  void _handleAttachmentDragEntered(DropEventDetails details) {
    if (!widget.enabled || _isDraggingAttachments) return;
    setState(() => _isDraggingAttachments = true);
  }

  void _handleAttachmentDragExited(DropEventDetails details) {
    if (!_isDraggingAttachments) return;
    setState(() => _isDraggingAttachments = false);
  }

  void _handleAttachmentDrop(DropDoneDetails details) {
    if (_isDraggingAttachments) {
      setState(() => _isDraggingAttachments = false);
    }
    if (!widget.enabled) return;
    unawaited(_attachDroppedItems(details.files));
  }

  Future<void> _attachDroppedItems(
    List<DropItem> items, {
    bool inlineImages = false,
  }) async {
    final selected = <PromptAttachment>[];
    var ignoredDirectories = 0;
    for (final item in items) {
      if (item is DropItemDirectory) {
        ignoredDirectories += 1;
        continue;
      }
      if (item.path.isEmpty) continue;
      final attachment = PromptAttachment.fromPath(
        path: item.path,
        name: item.name,
        mimeType: item.mimeType,
      );
      selected.add(attachment);
    }
    if (!mounted || !widget.enabled) return;
    final attachments = await _prepareAttachments(
      selected,
      inlineImages: inlineImages,
    );
    if (!mounted || !widget.enabled) return;
    _addAttachments(attachments);
    if (ignoredDirectories > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ignoredDirectories == 1
                ? 'Folders cannot be attached. Drop individual files instead.'
                : '$ignoredDirectories folders were skipped. Drop individual files instead.',
          ),
        ),
      );
    }
  }

  void _addAttachments(Iterable<PromptAttachment> selected) {
    if (!mounted || !widget.enabled) return;
    final before = _attachments.length;
    setState(() {
      for (final attachment in selected) {
        final duplicate = _attachments.any(
          (existing) => existing.identity == attachment.identity,
        );
        if (!duplicate) _attachments.add(attachment);
      }
    });
    if (_attachments.length != before) _draft.markDraftChanged();
  }

  void _removeAttachment(PromptAttachment attachment) {
    setState(() {
      _attachments.removeWhere((item) => item.identity == attachment.identity);
    });
    _draft.markDraftChanged();
  }

  void _setExternalAttachmentDragging(bool value) {
    if (!mounted || !widget.enabled || _isDraggingAttachments == value) {
      return;
    }
    setState(() => _isDraggingAttachments = value);
  }

  Future<PromptAttachment?> _inlineImageAttachment(
    PromptAttachment attachment,
  ) async {
    try {
      return await (identical(
            widget.readDroppedImage,
            readDroppedImageAttachment,
          )
          ? ChatPlatformScope.of(context).readImage(attachment)
          : widget.readDroppedImage(attachment));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not attach image: $error')),
        );
      }
      return null;
    }
  }

  Future<List<PromptAttachment>> _prepareAttachments(
    Iterable<PromptAttachment> selected, {
    required bool inlineImages,
  }) async {
    final prepared = <PromptAttachment>[];
    final external = <PromptAttachment>[];
    for (final attachment in selected) {
      if (attachment.isInline ||
          attachment.path.isEmpty ||
          !await _isOutsideWorkspace(attachment.path)) {
        prepared.add(attachment);
      } else {
        external.add(attachment);
      }
    }

    if (external.isNotEmpty) {
      final approved = await _confirmOutsideWorkspaceRead(external);
      if (!mounted || !approved) return prepared;
      prepared.addAll(
        external.map(
          (attachment) =>
              attachment.copyWith(userApprovedOutsideWorkspace: true),
        ),
      );
    }

    if (widget.imageAttachmentLimitation != null) {
      for (var index = 0; index < prepared.length; index += 1) {
        final attachment = prepared[index];
        if (attachment.isImage && !attachment.isInline) {
          prepared[index] = attachment.copyWith(forceResourceLink: true);
        }
      }
    }

    if (!inlineImages || widget.promptCapabilities?.image != true) {
      return prepared;
    }

    final projected = <PromptAttachment>[];
    for (final attachment in prepared) {
      if (!attachment.isImage || attachment.isInline) {
        projected.add(attachment);
        continue;
      }
      final inlineAttachment = await _inlineImageAttachment(attachment);
      if (inlineAttachment != null) projected.add(inlineAttachment);
    }
    return projected;
  }

  Future<bool> _isOutsideWorkspace(String path) async {
    if (widget.workspaceRoots.isEmpty) return false;
    final normalizedPath = await _resolvedPath(path, isDirectory: false);
    for (final root in widget.workspaceRoots) {
      final trimmed = root.trim();
      if (trimmed.isEmpty) continue;
      final normalizedRoot = await _resolvedPath(trimmed, isDirectory: true);
      if (p.equals(normalizedPath, normalizedRoot) ||
          p.isWithin(normalizedRoot, normalizedPath)) {
        return false;
      }
    }
    return true;
  }

  Future<String> _resolvedPath(String path, {required bool isDirectory}) =>
      ChatPlatformScope.of(context).resolvePath(path, isDirectory: isDirectory);

  Future<bool> _confirmOutsideWorkspaceRead(
    List<PromptAttachment> attachments,
  ) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: Key('prompt-outside-workspace-confirmation'),
        title: Text('Allow access outside this workspace?'),
        content: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                attachments.length == 1
                    ? 'This app needs to read this file once to attach it to '
                          'the current prompt.'
                    : 'This app needs to read these files once to attach '
                          'them to the current prompt.',
              ),
              SizedBox(height: 12),
              Container(
                constraints: BoxConstraints(maxHeight: 180),
                padding: EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: ChatTheme.of(context).surfaceRaised,
                  borderRadius: BorderRadius.circular(
                    context.ianvs.panelRadius,
                  ),
                  border: Border.all(color: ChatTheme.of(context).border),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final attachment in attachments)
                        Padding(
                          padding: EdgeInsets.symmetric(vertical: 3),
                          child: SelectableText(
                            attachment.path,
                            style: TextStyle(
                              color: ChatTheme.of(context).textSecondary,
                              fontFamily:
                                  context.ianvsTypography.code.fontFamily,
                              fontFamilyFallback: context
                                  .ianvsTypography
                                  .code
                                  .fontFamilyFallback,
                              fontSize: 11,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: 10),
              Text(
                'This approval applies only to these attachments and does not '
                'grant access to the containing folder.',
                style: TextStyle(
                  color: ChatTheme.of(context).textSecondary,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: Key('prompt-outside-workspace-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel'),
          ),
          FilledButton(
            key: Key('prompt-outside-workspace-allow-once'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Allow once'),
          ),
        ],
      ),
    );
    return approved == true;
  }

  Future<void> _pasteClipboardImageOrText() async {
    try {
      final image = await widget.readClipboardImage();
      if (!mounted || !widget.enabled) return;
      if (image != null) {
        _addAttachments(<PromptAttachment>[image]);
        return;
      }
    } on MissingPluginException {
      // Fall through to plain text paste on platforms without image support.
    } on PlatformException catch (error) {
      if (error.code != 'clipboard_image_unavailable') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                error.message ?? 'Could not paste clipboard image.',
              ),
            ),
          );
        }
        return;
      }
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not paste clipboard image: $error')),
        );
      }
      return;
    }

    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || clipboard?.text == null) return;
    _insertClipboardText(clipboard!.text!);
  }

  void _insertClipboardText(String text) {
    final value = _controller.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    final nextText = value.text.replaceRange(start, end, text);
    final caret = start + text.length;
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: caret),
    );
    _handlePromptChanged(nextText);
  }
}

class PromptAttachmentDropRegion extends StatefulWidget {
  const PromptAttachmentDropRegion({
    super.key,
    required this.controller,
    required this.enabled,
    required this.promptCapabilities,
    required this.child,
  });

  final PromptAttachmentController controller;
  final bool enabled;
  final ChatPromptCapabilities? promptCapabilities;
  final Widget child;

  @override
  State<PromptAttachmentDropRegion> createState() =>
      _PromptAttachmentDropRegionState();
}

class _PromptAttachmentDropRegionState
    extends State<PromptAttachmentDropRegion> {
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant PromptAttachmentDropRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!widget.enabled ||
            !identical(widget.controller, oldWidget.controller)) &&
        _dragging) {
      oldWidget.controller.setDragging(false);
      _dragging = false;
    }
  }

  @override
  void dispose() {
    if (_dragging) widget.controller.setDragging(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      key: Key('prompt-conversation-drop-target'),
      enable: widget.enabled,
      onDragEntered: (_) => _setDragging(true),
      onDragExited: (_) => _setDragging(false),
      onDragDone: (details) {
        _setDragging(false);
        unawaited(
          widget.controller.addDroppedItems(details.files, inlineImages: true),
        );
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_dragging)
            IgnorePointer(
              child: ColoredBox(
                key: Key('prompt-conversation-drop-overlay'),
                color: ChatTheme.of(context).surface.withValues(alpha: 0.82),
                child: Center(
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                    decoration: BoxDecoration(
                      color: ChatTheme.of(context).surface,
                      borderRadius: BorderRadius.circular(
                        context.ianvs.panelRadius,
                      ),
                      border: Border.all(
                        color: ChatTheme.of(context).textSecondary,
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x18000000),
                          blurRadius: 28,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.add_photo_alternate_outlined,
                          color: ChatTheme.of(context).textPrimary,
                          size: 28,
                        ),
                        SizedBox(height: 8),
                        Text(
                          widget.promptCapabilities?.image == true
                              ? 'Drop images anywhere to attach'
                              : 'Drop files anywhere to attach',
                          style: TextStyle(
                            color: ChatTheme.of(context).textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _setDragging(bool value) {
    if (!widget.enabled || _dragging == value) return;
    setState(() => _dragging = value);
    widget.controller.setDragging(value);
  }
}

class _AttachmentDropIndicator extends StatelessWidget {
  const _AttachmentDropIndicator({required this.kinds});

  final List<PromptAttachmentKind> kinds;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('prompt-attachment-drop-indicator'),
      width: double.infinity,
      margin: EdgeInsets.fromLTRB(8, 8, 8, 4),
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(context.ianvs.controlRadius),
        border: Border.all(
          color: ChatTheme.of(context).primary.withValues(alpha: 0.34),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.file_download_outlined,
            size: 18,
            color: ChatTheme.of(context).primaryDark,
          ),
          SizedBox(width: 8),
          Flexible(
            child: Text(
              _attachmentDropLabel(kinds),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: ChatTheme.of(context).primaryDark,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentPickerControl extends StatelessWidget {
  const _AttachmentPickerControl({
    required this.enabled,
    required this.promptCapabilities,
    required this.onSelected,
  });

  final bool enabled;
  final ChatPromptCapabilities? promptCapabilities;
  final ValueChanged<PromptAttachmentKind> onSelected;

  @override
  Widget build(BuildContext context) {
    final kinds = _availableAttachmentKinds(promptCapabilities);
    if (kinds.isEmpty) return const SizedBox.shrink();
    final tooltip = _attachmentPickerTooltip(kinds);
    if (kinds.length == 1) {
      return SizedBox(
        width: 34,
        height: 34,
        child: Semantics(
          button: true,
          label: tooltip,
          child: IconButton(
            tooltip: tooltip,
            onPressed: enabled ? () => onSelected(kinds.single) : null,
            icon: Icon(
              CupertinoIcons.add,
              key: Key('prompt-attachment-picker'),
            ),
            color: ChatTheme.of(context).textSecondary,
            disabledColor: ChatTheme.of(context).textTertiary,
            iconSize: 19,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(width: 34, height: 34),
            splashRadius: 17,
          ),
        ),
      );
    }

    return SizedBox(
      width: 34,
      height: 34,
      child: PopupMenuButton<PromptAttachmentKind>(
        tooltip: tooltip,
        enabled: enabled,
        onSelected: onSelected,
        itemBuilder: (context) => <PopupMenuEntry<PromptAttachmentKind>>[
          for (final kind in kinds)
            PopupMenuItem<PromptAttachmentKind>(
              value: kind,
              child: _AttachmentPickerMenuItem(
                kind: kind,
                embedsFiles: promptCapabilities?.embeddedContext == true,
              ),
            ),
        ],
        icon: Icon(CupertinoIcons.add, key: Key('prompt-attachment-picker')),
        padding: EdgeInsets.zero,
        color: ChatTheme.of(context).surface,
        iconColor: ChatTheme.of(context).textSecondary,
        iconSize: 19,
      ),
    );
  }
}

List<PromptAttachmentKind> _availableAttachmentKinds(
  ChatPromptCapabilities? capabilities,
) => <PromptAttachmentKind>[
  if (capabilities?.files != false) PromptAttachmentKind.file,
  if (capabilities?.image == true) PromptAttachmentKind.image,
  if (capabilities?.audio == true) PromptAttachmentKind.audio,
];

String _attachmentDropLabel(List<PromptAttachmentKind> kinds) {
  final labels = kinds
      .map(
        (kind) => switch (kind) {
          PromptAttachmentKind.file => 'files',
          PromptAttachmentKind.image => 'images',
          PromptAttachmentKind.audio => 'audio',
        },
      )
      .toList(growable: false);
  if (labels.length == 1) return 'Drop ${labels.single} here';
  return 'Drop ${labels.sublist(0, labels.length - 1).join(', ')} or ${labels.last} here';
}

class _AttachmentPickerMenuItem extends StatelessWidget {
  const _AttachmentPickerMenuItem({
    required this.kind,
    required this.embedsFiles,
  });

  final PromptAttachmentKind kind;
  final bool embedsFiles;

  @override
  Widget build(BuildContext context) {
    final (icon, label, description) = switch (kind) {
      PromptAttachmentKind.file => (
        Icons.attach_file_rounded,
        'Add file',
        embedsFiles
            ? 'Embedded with ACP context'
            : 'Shared as an ACP resource link',
      ),
      PromptAttachmentKind.image => (
        Icons.image_outlined,
        'Add image',
        'Supported by the connected ACP agent',
      ),
      PromptAttachmentKind.audio => (
        Icons.audio_file_outlined,
        'Add audio',
        'Supported by the connected ACP agent',
      ),
    };
    return Row(
      children: [
        Icon(icon, color: ChatTheme.of(context).primaryDark, size: 19),
        SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ChatTheme.of(context).textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ChatTheme.of(context).textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _attachmentPickerTooltip(List<PromptAttachmentKind> kinds) {
  final labels = kinds
      .map(
        (kind) => switch (kind) {
          PromptAttachmentKind.file => 'file',
          PromptAttachmentKind.image => 'image',
          PromptAttachmentKind.audio => 'audio',
        },
      )
      .toList(growable: false);
  if (labels.length == 1) return 'Attach ${labels.single}';
  return 'Attach ${labels.sublist(0, labels.length - 1).join(', ')} or ${labels.last}';
}

class _PromptIdleWarning extends StatelessWidget {
  const _PromptIdleWarning({required this.onStop});

  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('prompt-idle-warning'),
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(12, 9, 8, 9),
      decoration: BoxDecoration(
        color: ChatTheme.of(context).warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
        border: Border.all(
          color: ChatTheme.of(context).warning.withValues(alpha: 0.28),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.schedule_rounded,
            size: 17,
            color: ChatTheme.of(context).warning,
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'No agent updates for a while. The adapter may still be '
              'finishing this turn.',
              style: TextStyle(
                color: ChatTheme.of(context).textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            key: Key('prompt-idle-warning-stop'),
            onPressed: onStop,
            style: TextButton.styleFrom(
              foregroundColor: ChatTheme.of(context).textPrimary,
              minimumSize: Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: 10),
              textStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            child: Text('Stop'),
          ),
        ],
      ),
    );
  }
}

class _PromptQueueTray extends StatelessWidget {
  const _PromptQueueTray({
    required this.prompts,
    required this.onGuide,
    required this.onRemove,
    required this.onClear,
    required this.onReorder,
  });

  final List<ChatQueuedPrompt> prompts;
  final ValueChanged<int>? onGuide;
  final ValueChanged<int>? onRemove;
  final VoidCallback? onClear;
  final void Function(int oldIndex, int newIndex)? onReorder;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('prompt-queue-tray'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: ChatTheme.of(context).surface,
        borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
        border: Border.all(color: ChatTheme.of(context).border),
        boxShadow: kElevationToShadow[2]!,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(13, 9, 10, 7),
            child: Row(
              children: [
                Icon(
                  Icons.playlist_play_rounded,
                  size: 18,
                  color: ChatTheme.of(context).textSecondary,
                ),
                SizedBox(width: 7),
                Text(
                  '${prompts.length} queued',
                  style: TextStyle(
                    color: ChatTheme.of(context).textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Spacer(),
                if (onClear != null)
                  TextButton.icon(
                    key: Key('clear-prompt-queue'),
                    onPressed: onClear,
                    icon: Icon(Icons.delete_sweep_outlined, size: 15),
                    label: Text(
                      'Clear all',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: ChatTheme.of(context).textSecondary,
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                if (onClear == null)
                  Text(
                    'Runs automatically after the current turn',
                    style: TextStyle(
                      color: ChatTheme.of(context).textTertiary,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: ChatTheme.of(context).borderSoft),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: 216),
            child: ReorderableListView.builder(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              padding: EdgeInsets.symmetric(vertical: 4),
              itemCount: prompts.length,
              onReorderItem: onReorder ?? (_, _) {},
              itemBuilder: (context, index) {
                final prompt = prompts[index];
                return _PromptQueueRow(
                  key: ValueKey('queued-prompt-${prompt.id}'),
                  prompt: prompt,
                  index: index,
                  canReorder: onReorder != null,
                  onGuide: onGuide == null ? null : () => onGuide!(prompt.id),
                  onRemove: onRemove == null
                      ? null
                      : () => onRemove!(prompt.id),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PromptQueueRow extends StatelessWidget {
  const _PromptQueueRow({
    super.key,
    required this.prompt,
    required this.index,
    required this.canReorder,
    required this.onGuide,
    required this.onRemove,
  });

  final ChatQueuedPrompt prompt;
  final int index;
  final bool canReorder;
  final VoidCallback? onGuide;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final label = prompt.text.trim().isEmpty
        ? '${prompt.attachments.length} attachment'
        : prompt.text.trim();
    return Material(
      color: prompt.guide
          ? ChatTheme.of(context).surfaceMuted
          : Colors.transparent,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 3, 5, 3),
        child: Row(
          children: [
            if (canReorder)
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: EdgeInsets.all(5),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: 16,
                    color: ChatTheme.of(context).textTertiary,
                  ),
                ),
              )
            else
              SizedBox(width: 26),
            Icon(
              prompt.guide
                  ? Icons.subdirectory_arrow_right_rounded
                  : Icons.turn_right_rounded,
              size: 16,
              color: prompt.guide
                  ? ChatTheme.of(context).textPrimary
                  : ChatTheme.of(context).textTertiary,
            ),
            SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ChatTheme.of(context).textPrimary,
                  fontSize: 12,
                  fontWeight: prompt.guide ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            if (prompt.attachments.isNotEmpty) ...[
              SizedBox(width: 6),
              Text(
                '${prompt.attachments.length} attachment'
                '${prompt.attachments.length == 1 ? '' : 's'}',
                style: TextStyle(
                  color: ChatTheme.of(context).textTertiary,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            SizedBox(width: 4),
            Tooltip(
              message: prompt.guide
                  ? 'Guidance will run first after the current turn stops'
                  : 'Stop the current turn and guide it with this message',
              child: TextButton.icon(
                key: Key('guide-queued-prompt-${prompt.id}'),
                onPressed: onGuide,
                style: TextButton.styleFrom(
                  foregroundColor: ChatTheme.of(context).textSecondary,
                  padding: EdgeInsets.symmetric(horizontal: 7),
                  minimumSize: Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  prompt.guide
                      ? Icons.near_me_rounded
                      : Icons.subdirectory_arrow_right_rounded,
                  size: 15,
                ),
                label: Text(prompt.guide ? 'Guiding' : 'Guide'),
              ),
            ),
            IconButton(
              key: Key('remove-queued-prompt-${prompt.id}'),
              tooltip: 'Remove from queue',
              onPressed: onRemove,
              visualDensity: VisualDensity.standard,
              constraints: BoxConstraints.tightFor(width: 30, height: 30),
              iconSize: 16,
              icon: Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _PromptActionButton extends StatelessWidget {
  const _PromptActionButton({
    required this.isSending,
    required this.canSend,
    required this.onSend,
    required this.onStop,
  });

  final bool isSending;
  final bool canSend;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final primary = SizedBox(
      width: 36,
      height: 36,
      child: Tooltip(
        message: isSending
            ? (ChatStrings.of(context)?.stop ?? 'Stop')
            : (ChatStrings.of(context)?.send ?? 'Send'),
        child: FilledButton(
          onPressed: isSending ? onStop : (canSend ? onSend : null),
          key: Key('prompt-action-button'),
          style: FilledButton.styleFrom(
            foregroundColor: IanvsTheme.foregroundFor(
              ChatTheme.of(context).accent,
            ),
            disabledForegroundColor: ChatTheme.of(context).textTertiary,
            backgroundColor: ChatTheme.of(context).accent,
            disabledBackgroundColor: ChatTheme.of(context).surfaceMuted,
            elevation: 0,
            padding: EdgeInsets.zero,
            shape: CircleBorder(),
          ),
          child: Icon(
            isSending ? CupertinoIcons.stop_fill : CupertinoIcons.arrow_up,
            size: 19,
          ),
        ),
      ),
    );
    if (!isSending) return primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canSend) ...[
          Tooltip(
            message: 'Add this message to the queue',
            child: IconButton(
              key: Key('prompt-queue-button'),
              onPressed: onSend,
              visualDensity: VisualDensity.standard,
              iconSize: 19,
              icon: Icon(Icons.playlist_add_rounded),
            ),
          ),
          SizedBox(width: 4),
        ],
        primary,
      ],
    );
  }
}

IconData _policyIcon(ChatToolCallExecutionPolicy policy) {
  return switch (policy) {
    ChatToolCallExecutionPolicy.defaultPermissions => CupertinoIcons.shield,
    ChatToolCallExecutionPolicy.autoReview => CupertinoIcons.checkmark_shield,
    ChatToolCallExecutionPolicy.fullAccess => CupertinoIcons.infinite,
  };
}

String _policyLabel(ChatToolCallExecutionPolicy policy) {
  return switch (policy) {
    ChatToolCallExecutionPolicy.defaultPermissions => '默认权限',
    ChatToolCallExecutionPolicy.autoReview => '自动审查',
    ChatToolCallExecutionPolicy.fullAccess => '完全访问权限',
  };
}

String _policyDescription(
  ChatToolCallExecutionPolicy policy, {
  required bool hasPermissionReviewer,
}) {
  return switch (policy) {
    ChatToolCallExecutionPolicy.defaultPermissions => 'Agent 请求授权时由你确认',
    ChatToolCallExecutionPolicy.autoReview =>
      hasPermissionReviewer ? '先审查授权请求，未决时再确认' : '信任规则未命中时再确认',
    ChatToolCallExecutionPolicy.fullAccess => '自动批准 Agent 的授权请求',
  };
}

class _HostedPromptInput extends PromptInput {
  const _HostedPromptInput({
    super.key,
    required this.editor,
    required this.actions,
    super.header,
    super.contextStrip,
    super.footer,
    this.padding = const EdgeInsets.all(12),
  }) : super(
         isSending: false,
         onSend: _unusedHostedSend,
         onStop: _unusedHostedStop,
       );
  final Widget editor;
  final Widget actions;
  final EdgeInsetsGeometry padding;

  @override
  State<PromptInput> createState() => _HostedPromptInputState();
}

class _HostedPromptInputState extends State<PromptInput> {
  @override
  Widget build(BuildContext context) {
    final hosted = widget as _HostedPromptInput;
    return Align(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: ChatTheme.of(context).contentMaxWidth,
        ),
        child: Container(
          padding: hosted.padding,
          decoration: _promptSurfaceDecoration(context, false),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hosted.header != null) hosted.header!,
              if (hosted.contextStrip != null) hosted.contextStrip!,
              KeyedSubtree(
                key: const ValueKey('hosted-prompt-editor'),
                child: hosted.editor,
              ),
              KeyedSubtree(
                key: const ValueKey('hosted-prompt-actions'),
                child: hosted.actions,
              ),
              if (hosted.footer != null) hosted.footer!,
            ],
          ),
        ),
      ),
    );
  }
}
