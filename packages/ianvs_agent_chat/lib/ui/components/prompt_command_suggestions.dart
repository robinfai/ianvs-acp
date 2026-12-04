part of 'prompt_input.dart';

class _CommandSuggestionPanel extends StatelessWidget {
  const _CommandSuggestionPanel({
    required this.entries,
    required this.parameterPreviews,
    required this.onSelect,
  });

  final List<_CommandSearchEntry> entries;
  final Map<_CommandSearchEntry, BoundedMetadataPreview?> parameterPreviews;
  final ValueChanged<_CommandSearchEntry> onSelect;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: 154),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(6, 6, 6, 4),
        itemBuilder: (context, index) {
          final entry = entries[index];
          return _CommandSuggestionTile(
            invocation: entry.invocation,
            description: entry.description,
            onTap: () => onSelect(entry),
            parametersPreview: parameterPreviews[entry],
          );
        },
        separatorBuilder: (_, _) => SizedBox(height: 3),
        itemCount: entries.length,
      ),
    );
  }
}

final class _CommandSearchEntry {
  _CommandSearchEntry({
    required this.command,
    required this.invocation,
    required this.lowerName,
    required this.lowerDescription,
    required this.description,
  });

  final Map<String, Object?> command;
  final String invocation;
  final String lowerName;
  final String lowerDescription;
  final String description;
}

class _CommandSuggestionTile extends StatelessWidget {
  const _CommandSuggestionTile({
    required this.invocation,
    required this.description,
    required this.onTap,
    required this.parametersPreview,
  });

  final String invocation;
  final String description;
  final VoidCallback onTap;
  final BoundedMetadataPreview? parametersPreview;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(context.ianvs.controlRadius),
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: 38),
        padding: EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: ChatTheme.of(context).surfaceRaised,
          borderRadius: BorderRadius.circular(context.ianvs.controlRadius),
          border: Border.all(color: ChatTheme.of(context).border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.terminal_rounded,
                  color: ChatTheme.of(context).primaryDark,
                  size: 15,
                ),
                SizedBox(width: 7),
                SizedBox(
                  width: 126,
                  child: Text(
                    invocation,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ChatTheme.of(context).textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                    ),
                  ),
                ),
                if (description.isNotEmpty) ...[
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      description,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ChatTheme.of(context).textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (parametersPreview != null) ...[
              SizedBox(height: 3),
              SelectableText(
                parametersPreview!.text,
                key: Key('command-parameters-preview'),
                maxLines: 1,
                style: TextStyle(
                  color: ChatTheme.of(context).textTertiary,
                  fontFamily: context.ianvsTypography.code.fontFamily,
                  fontFamilyFallback:
                      context.ianvsTypography.code.fontFamilyFallback,
                  fontSize: 10,
                ),
              ),
              if (parametersPreview!.omission != null)
                Text(
                  'Details omitted · ${parametersPreview!.omission!.resource}',
                  style: TextStyle(
                    color: ChatTheme.of(context).warning,
                    fontSize: 10,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

String _commandInvocationFromName(String name) {
  if (name.isEmpty) return '';
  return name.startsWith('/') ? name : '/$name';
}

String? _scanBoundedCommandQuery(
  String input, {
  required ChatInputBudget budget,
}) {
  const maxCommandQueryCodeUnits = 1024;
  final limit = budget.maxStructuredStringBytes < maxCommandQueryCodeUnits
      ? budget.maxStructuredStringBytes
      : maxCommandQueryCodeUnits;
  final inputLength = input.length;
  var index = 0;

  while (index < inputLength) {
    if (index >= limit) return null;
    final scalar = _commandQueryScalarAt(input, index, limit: limit);
    if (scalar == null) return null;
    if (!_isUnicodeWhitespace(scalar.codePoint)) break;
    index += scalar.codeUnits;
  }
  if (index >= inputLength || index >= limit) return null;
  if (input.codeUnitAt(index) != 0x2f) return null;
  index += 1;
  final queryStart = index;

  while (index < inputLength) {
    if (index >= limit) return null;
    final scalar = _commandQueryScalarAt(input, index, limit: limit);
    if (scalar == null || _isUnicodeWhitespace(scalar.codePoint)) return null;
    index += scalar.codeUnits;
  }
  return input.substring(queryStart, index).toLowerCase();
}

({int codePoint, int codeUnits})? _commandQueryScalarAt(
  String input,
  int index, {
  required int limit,
}) {
  final first = input.codeUnitAt(index);
  if (first < 0xd800 || first > 0xdbff) {
    return (codePoint: first, codeUnits: 1);
  }
  final secondIndex = index + 1;
  if (secondIndex >= input.length) {
    return (codePoint: first, codeUnits: 1);
  }
  if (secondIndex >= limit) return null;
  final second = input.codeUnitAt(secondIndex);
  if (second < 0xdc00 || second > 0xdfff) {
    return (codePoint: first, codeUnits: 1);
  }
  return (
    codePoint: 0x10000 + ((first - 0xd800) << 10) + second - 0xdc00,
    codeUnits: 2,
  );
}

bool _isUnicodeWhitespace(int codePoint) {
  return (codePoint >= 0x09 && codePoint <= 0x0d) ||
      codePoint == 0x20 ||
      codePoint == 0x85 ||
      codePoint == 0xa0 ||
      codePoint == 0x1680 ||
      (codePoint >= 0x2000 && codePoint <= 0x200a) ||
      codePoint == 0x2028 ||
      codePoint == 0x2029 ||
      codePoint == 0x202f ||
      codePoint == 0x205f ||
      codePoint == 0x3000;
}

String _commandString(Map<String, Object?> command, String key) {
  final value = command[key];
  return value is String ? value.trim() : '';
}
