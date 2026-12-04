part of 'prompt_input.dart';

class _AttachmentTray extends StatelessWidget {
  const _AttachmentTray({
    required this.attachments,
    required this.promptCapabilities,
    required this.onRemove,
  });

  final List<PromptAttachment> attachments;
  final ChatPromptCapabilities? promptCapabilities;
  final ValueChanged<PromptAttachment> onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final attachment in attachments)
              _AttachmentChip(
                key: ValueKey(attachment.identity),
                attachment: attachment,
                promptCapabilities: promptCapabilities,
                onRemove: () => onRemove(attachment),
              ),
          ],
        ),
      ),
    );
  }
}

class _ImageAttachmentLimitationNotice extends StatelessWidget {
  const _ImageAttachmentLimitationNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: Container(
        key: Key('prompt-image-model-limitation'),
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: ChatTheme.of(context).warning.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(context.ianvs.panelRadius),
          border: Border.all(
            color: ChatTheme.of(context).warning.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(
                Icons.visibility_off_outlined,
                size: 15,
                color: ChatTheme.of(context).warning,
              ),
            ),
            SizedBox(width: 7),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: ChatTheme.of(context).textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({
    super.key,
    required this.attachment,
    required this.promptCapabilities,
    required this.onRemove,
  });

  final PromptAttachment attachment;
  final ChatPromptCapabilities? promptCapabilities;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    if (attachment.isImage && promptCapabilities?.image == true) {
      return _ImageAttachmentPreview(
        attachment: attachment,
        onRemove: onRemove,
      );
    }
    final size = attachment.displaySize;
    final mode = attachment.promptMode(promptCapabilities);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 320),
      child: Container(
        padding: EdgeInsets.fromLTRB(8, 4, 4, 4),
        decoration: BoxDecoration(
          color: ChatTheme.of(context).surfaceRaised,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: ChatTheme.of(context).border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.insert_drive_file_outlined,
              color: ChatTheme.of(context).primaryDark,
              size: 14,
            ),
            SizedBox(width: 5),
            Flexible(
              child: Text(
                attachment.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ChatTheme.of(context).textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
            ),
            if (size.isNotEmpty) ...[
              SizedBox(width: 5),
              Text(
                size,
                style: TextStyle(
                  color: ChatTheme.of(context).textTertiary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
            ],
            SizedBox(width: 5),
            _AttachmentModeBadge(mode: mode),
            SizedBox(
              width: 24,
              height: 24,
              child: IconButton(
                onPressed: onRemove,
                tooltip: 'Remove attachment',
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.standard,
                iconSize: 14,
                color: ChatTheme.of(context).textSecondary,
                icon: Icon(Icons.close_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageAttachmentPreview extends StatefulWidget {
  const _ImageAttachmentPreview({
    required this.attachment,
    required this.onRemove,
  });

  final PromptAttachment attachment;
  final VoidCallback onRemove;

  @override
  State<_ImageAttachmentPreview> createState() =>
      _ImageAttachmentPreviewState();
}

class _ImageAttachmentPreviewState extends State<_ImageAttachmentPreview> {
  ImageProvider<Object>? _previewProvider;
  Object? _previewError;

  @override
  void initState() {
    super.initState();
    _updatePreviewProvider();
  }

  @override
  void didUpdateWidget(covariant _ImageAttachmentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment.data != widget.attachment.data ||
        oldWidget.attachment.path != widget.attachment.path) {
      _updatePreviewProvider();
    }
  }

  void _updatePreviewProvider() {
    _previewProvider = null;
    _previewError = null;
    final attachment = widget.attachment;
    final data = attachment.data;
    try {
      final ImageProvider<Object> source;
      if (data == null) {
        source = ChatPlatformScope.of(context).imageForPath(attachment.path);
      } else {
        source = MemoryImage(base64Decode(data));
      }
      _previewProvider = ResizeImage.resizeIfNeeded(164, 164, source);
    } on FormatException catch (error) {
      _previewError = error;
    }
  }

  @override
  Widget build(BuildContext context) {
    final attachment = widget.attachment;
    final provider = _previewProvider;
    final preview = provider == null
        ? _imageErrorBuilder(
            context,
            _previewError ?? FormatException('Invalid image data'),
            null,
          )
        : Image(
            image: provider,
            width: 82,
            height: 82,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: _imageErrorBuilder,
          );

    return Semantics(
      label: 'Attached image ${attachment.name}',
      child: Tooltip(
        message: attachment.name,
        child: SizedBox(
          key: Key('prompt-image-attachment-${attachment.name}'),
          width: 88,
          height: 88,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: ChatTheme.of(context).surfaceRaised,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: ChatTheme.of(context).borderSoft),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: preview,
                  ),
                ),
              ),
              Positioned(
                top: 5,
                right: 5,
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: IconButton.filled(
                    key: Key(
                      'prompt-image-attachment-remove-${attachment.name}',
                    ),
                    onPressed: widget.onRemove,
                    tooltip: 'Remove image',
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.standard,
                    style: IconButton.styleFrom(
                      backgroundColor: ChatTheme.of(context).textPrimary,
                      foregroundColor: ChatTheme.of(context).surface,
                    ),
                    iconSize: 16,
                    icon: Icon(CupertinoIcons.xmark),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _imageErrorBuilder(
    BuildContext context,
    Object error,
    StackTrace? stackTrace,
  ) {
    return ColoredBox(
      color: ChatTheme.of(context).surfaceRaised,
      child: Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: ChatTheme.of(context).textTertiary,
          size: 24,
        ),
      ),
    );
  }
}

class _AttachmentModeBadge extends StatelessWidget {
  const _AttachmentModeBadge({required this.mode});

  final PromptAttachmentPromptMode mode;

  @override
  Widget build(BuildContext context) {
    final color = _attachmentModeColor(context, mode);
    return Tooltip(
      message: _attachmentModeTooltip(mode),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.24)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_attachmentModeIcon(mode), size: 11, color: color),
            SizedBox(width: 3),
            Text(
              _attachmentModeLabel(mode),
              style: TextStyle(
                color: color,
                fontSize: 10,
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

IconData _attachmentModeIcon(PromptAttachmentPromptMode mode) {
  return switch (mode) {
    PromptAttachmentPromptMode.image => Icons.image_outlined,
    PromptAttachmentPromptMode.audio => Icons.graphic_eq_rounded,
    PromptAttachmentPromptMode.embeddedResource => Icons.data_object_rounded,
    PromptAttachmentPromptMode.resourceLink => Icons.link_rounded,
  };
}

Color _attachmentModeColor(
  BuildContext context,
  PromptAttachmentPromptMode mode,
) {
  return switch (mode) {
    PromptAttachmentPromptMode.image => ChatTheme.of(context).primaryDark,
    PromptAttachmentPromptMode.audio => ChatTheme.of(context).primaryDark,
    PromptAttachmentPromptMode.embeddedResource => ChatTheme.of(
      context,
    ).success,
    PromptAttachmentPromptMode.resourceLink => ChatTheme.of(
      context,
    ).textSecondary,
  };
}

String _attachmentModeLabel(PromptAttachmentPromptMode mode) {
  return switch (mode) {
    PromptAttachmentPromptMode.image => 'Image',
    PromptAttachmentPromptMode.audio => 'Audio',
    PromptAttachmentPromptMode.embeddedResource => 'Embed',
    PromptAttachmentPromptMode.resourceLink => 'Link',
  };
}

String _attachmentModeTooltip(PromptAttachmentPromptMode mode) {
  return switch (mode) {
    PromptAttachmentPromptMode.image => 'Sent as image content',
    PromptAttachmentPromptMode.audio => 'Sent as audio content',
    PromptAttachmentPromptMode.embeddedResource => 'Embedded as resource data',
    PromptAttachmentPromptMode.resourceLink => 'Sent as a resource link',
  };
}

BoxDecoration _promptSurfaceDecoration(BuildContext context, bool dragging) =>
    BoxDecoration(
      color: dragging
          ? ChatTheme.of(context).accentMist
          : ChatTheme.of(context).surfaceRaised,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(
        color: dragging
            ? ChatTheme.of(context).accent
            : ChatTheme.of(context).borderSoft.withValues(alpha: .7),
        width: dragging ? 2 : .75,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(
            alpha: Theme.of(context).brightness == Brightness.dark
                ? .16
                : (dragging ? .08 : .035),
          ),
          blurRadius: dragging ? 24 : 18,
          offset: const Offset(0, 3),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: .02),
          blurRadius: 2,
          offset: const Offset(0, 1),
        ),
      ],
    );

void _unusedHostedSend(String text, List<PromptAttachment> attachments) {}
void _unusedHostedStop() {}
