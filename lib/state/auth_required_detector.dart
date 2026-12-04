import 'dart:collection';

const int _maxAuthErrorTraversalDepth = 16;
const int _maxAuthErrorTraversalNodes = 256;
const int _maxAuthErrorStringCodeUnits = 64 * 1024;
const int _maxAuthErrorStringCodeUnitsPerValue = 4 * 1024;

final class _AuthValueWork {
  const _AuthValueWork({
    required this.value,
    required this.depth,
    this.knownText,
    this.textWasAlreadyRendered = false,
  });

  final Object? value;
  final int depth;
  final String? knownText;
  final bool textWasAlreadyRendered;
}

final class _AuthIteratorWork {
  const _AuthIteratorWork({
    required this.iterator,
    required this.childDepth,
    required this.yieldsMapEntries,
  });

  final Iterator<dynamic> iterator;
  final int childDepth;
  final bool yieldsMapEntries;
}

final class AuthRequiredDetector {
  final Set<Object> _seen = HashSet<Object>.identity();
  final Queue<Object> _pending = Queue<Object>();
  int _visitedNodes = 0;
  int _inspectedStringCodeUnits = 0;

  bool contains(
    Object? value, {
    String? knownText,
    bool textWasAlreadyRendered = false,
  }) {
    if (_visitedNodes >= _maxAuthErrorTraversalNodes) return false;
    _pending.addLast(
      _AuthValueWork(
        value: value,
        depth: 0,
        knownText: knownText,
        textWasAlreadyRendered: textWasAlreadyRendered,
      ),
    );
    while (_pending.isNotEmpty && _visitedNodes < _maxAuthErrorTraversalNodes) {
      final work = _pending.removeFirst();
      if (work is _AuthValueWork) {
        _visitedNodes += 1;
        if (_visitValue(work)) {
          _pending.clear();
          return true;
        }
      } else if (work is _AuthIteratorWork) {
        _advanceIterator(work);
      }
    }
    if (_visitedNodes >= _maxAuthErrorTraversalNodes) _pending.clear();
    return false;
  }

  bool _visitValue(_AuthValueWork work) {
    final value = work.value;
    if (work.depth > _maxAuthErrorTraversalDepth || value == null) {
      return false;
    }
    if (!_seen.add(value)) return false;

    if (_containsToken(work.knownText)) return true;
    if (value is String) {
      if (work.textWasAlreadyRendered) return false;
      return _containsToken(value);
    }
    if (value is Map) {
      _enqueueMapIterator(value, work.depth + 1);
      return false;
    }
    if (value is Iterable) {
      _enqueueIterableIterator(value, work.depth + 1);
      return false;
    }

    if (!work.textWasAlreadyRendered && work.knownText == null) {
      if (_containsToken(_guardedToString(value))) return true;
    }
    for (final fieldName in const ['message', 'code', 'cause', 'data']) {
      _pending.addLast(
        _AuthValueWork(
          value: _dynamicField(value, fieldName),
          depth: work.depth + 1,
        ),
      );
    }
    return false;
  }

  void _enqueueMapIterator(Map<dynamic, dynamic> value, int childDepth) {
    try {
      _pending.addLast(
        _AuthIteratorWork(
          iterator: value.entries.iterator,
          childDepth: childDepth,
          yieldsMapEntries: true,
        ),
      );
    } on Object {
      return;
    }
  }

  void _enqueueIterableIterator(Iterable<dynamic> value, int childDepth) {
    try {
      _pending.addLast(
        _AuthIteratorWork(
          iterator: value.iterator,
          childDepth: childDepth,
          yieldsMapEntries: false,
        ),
      );
    } on Object {
      return;
    }
  }

  void _advanceIterator(_AuthIteratorWork work) {
    try {
      if (!work.iterator.moveNext()) return;
      final current = work.iterator.current;
      if (work.yieldsMapEntries) {
        final entry = current as MapEntry<dynamic, dynamic>;
        _pending.addLast(
          _AuthValueWork(value: entry.key, depth: work.childDepth),
        );
        _pending.addLast(
          _AuthValueWork(value: entry.value, depth: work.childDepth),
        );
      } else {
        _pending.addLast(
          _AuthValueWork(value: current, depth: work.childDepth),
        );
      }
      _pending.addLast(work);
    } on Object {
      return;
    }
  }

  bool _containsToken(String? value) {
    if (value == null ||
        _inspectedStringCodeUnits >= _maxAuthErrorStringCodeUnits) {
      return false;
    }
    final remaining = _maxAuthErrorStringCodeUnits - _inspectedStringCodeUnits;
    final perValueLength = value.length < _maxAuthErrorStringCodeUnitsPerValue
        ? value.length
        : _maxAuthErrorStringCodeUnitsPerValue;
    final inspectedLength = perValueLength < remaining
        ? perValueLength
        : remaining;
    _inspectedStringCodeUnits += inspectedLength;
    final inspected = inspectedLength == value.length
        ? value
        : value.substring(0, inspectedLength);
    return inspected.toLowerCase().contains('auth_required');
  }

  String? _guardedToString(Object value) {
    try {
      return value.toString();
    } on Object {
      return null;
    }
  }

  Object? _dynamicField(Object object, String fieldName) {
    try {
      final dynamic value = object;
      return switch (fieldName) {
        'cause' => value.cause,
        'code' => value.code,
        'data' => value.data,
        'message' => value.message,
        _ => null,
      };
    } on Object {
      return null;
    }
  }
}
