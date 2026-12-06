/// Splits [text] into consecutive `(start, end)` ranges of at most [limit]
/// UTF-16 code units that together cover the whole text.
///
/// Cuts are made, in order of preference, after the end of a sentence, after
/// a clause (comma, semicolon, colon), at whitespace, and only as a last
/// resort in the middle of a word. A surrogate pair is never split.
///
/// Kept free of platform imports so it can be unit-tested on any platform.
List<(int, int)> splitForSpeech(String text, int limit) {
  assert(limit > 1, 'limit must leave room for at least a surrogate pair');
  final chunks = <(int, int)>[];
  var start = 0;
  while (text.length - start > limit) {
    final window = start + limit;
    var cut = _lastBreak(text, start, window, _isSentenceEnd);
    if (cut <= start) cut = _lastBreak(text, start, window, _isClauseEnd);
    if (cut <= start) cut = _lastBreak(text, start, window, _isSpace);
    if (cut <= start) {
      cut = window;
      final last = text.codeUnitAt(cut - 1);
      if (last >= 0xD800 && last <= 0xDBFF) cut--; // high surrogate
    }
    chunks.add((start, cut));
    start = cut;
  }
  chunks.add((start, text.length));
  return chunks;
}

/// The largest index in `(start, window]` right after a character accepted
/// by [isBreak], or [start] if there is none.
int _lastBreak(
  String text,
  int start,
  int window,
  bool Function(String text, int index) isBreak,
) {
  for (var i = window; i > start + 1; i--) {
    if (isBreak(text, i - 1)) return i;
  }
  return start;
}

bool _isSpace(String text, int index) {
  final c = text.codeUnitAt(index);
  return c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D || c == 0xA0;
}

bool _followedBySpaceOrEnd(String text, int index) =>
    index + 1 >= text.length || _isSpace(text, index + 1);

bool _isSentenceEnd(String text, int index) {
  switch (text[index]) {
    case '\n' || '。' || '！' || '？':
      return true;
    case '.' || '!' || '?' || '…':
      // "3.14" and "example.com" are not sentence ends.
      return _followedBySpaceOrEnd(text, index);
    default:
      return false;
  }
}

bool _isClauseEnd(String text, int index) {
  switch (text[index]) {
    case '，' || '、' || '；':
      return true;
    case ',' || ';' || ':':
      return _followedBySpaceOrEnd(text, index);
    default:
      return false;
  }
}

/// The offsets at which the sentences of [text] start, in order.
///
/// The first entry is the first non-space character; text made only of
/// whitespace has no sentences.
List<int> sentenceStarts(String text) {
  final starts = <int>[];
  var i = 0;
  while (i < text.length && _isSpace(text, i)) {
    i++;
  }
  if (i < text.length) starts.add(i);
  for (; i < text.length; i++) {
    if (!_isSentenceEnd(text, i)) continue;
    var next = i + 1;
    while (next < text.length && _isSpace(text, next)) {
      next++;
    }
    if (next < text.length &&
        next > starts.last &&
        !_isSentenceEnd(text, next)) {
      starts.add(next);
    }
  }
  return starts;
}
