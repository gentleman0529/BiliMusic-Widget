import 'dart:math';

import 'package:bilimusic/domain/music.dart';

/// Playback order for a shuffle session. Peeking for preloading never advances it.
class ShuffleSession {
  ShuffleSession(this.random);
  final Random random;
  List<Music>? _queue;
  Map<String, int> _indices = {};
  final _history = <String>[];
  int _cursor = -1;
  final _remaining = <String>[];
  final _seen = <String>{};

  void sync(List<Music> queue) {
    if (identical(queue, _queue)) return;
    final old = _queue;
    _queue = queue;
    _indices = {for (var i = 0; i < queue.length; i++) queue[i].key: i};
    // Some Bilibili entries receive their cid only after the first stream lookup.
    final aliases = <String, String>{};
    final firstById = <String, String>{};
    for (final track in queue) {
      firstById.putIfAbsent(track.id, () => track.key);
    }
    for (final track in old ?? const <Music>[]) {
      if (track.cid.isEmpty && !_indices.containsKey(track.key)) {
        final resolved = firstById[track.id];
        if (resolved != null) aliases[track.key] = resolved;
      }
    }
    String resolve(String key) => aliases[key] ?? key;
    _cursor =
        _history
            .take(_cursor + 1)
            .where((k) => _indices.containsKey(resolve(k)))
            .length -
        1;
    final kept = _history.map(resolve).where(_indices.containsKey).toList();
    _history
      ..clear()
      ..addAll(kept);
    final seen = _seen.map(resolve).where(_indices.containsKey).toSet();
    _seen
      ..clear()
      ..addAll(seen);
    final remaining = _remaining
        .map(resolve)
        .where(_indices.containsKey)
        .toList();
    _remaining
      ..clear()
      ..addAll(remaining);
    if (_remaining.isNotEmpty) {
      final known = {..._remaining, ..._seen};
      for (final key in _indices.keys.where((k) => !known.contains(k))) {
        _remaining.insert(random.nextInt(_remaining.length + 1), key);
      }
    }
  }

  void select(String key) {
    if (_cursor >= 0 && _history[_cursor] == key) return;
    if (_cursor + 1 < _history.length && _history[_cursor + 1] == key) {
      _cursor++;
      return;
    }
    _history.removeRange(_cursor + 1, _history.length);
    _history.add(key);
    _cursor++;
    _seen.add(key);
    _remaining.remove(key);
  }

  int? get previous => _cursor > 0 ? _indices[_history[_cursor - 1]] : null;

  void rewind() {
    if (_cursor > 0) _cursor--;
  }

  int? next(List<Music> recent) {
    if (_indices.isEmpty) return null;
    if (_indices.length == 1) return 0;
    if (_cursor + 1 < _history.length) return _indices[_history[_cursor + 1]];
    if (_remaining.isEmpty) {
      final current = _cursor < 0 ? null : _history[_cursor];
      if (_seen.length == _indices.length) _seen.clear();
      final pool = _queue!.where((m) => !_seen.contains(m.key)).toList();
      // Prefer orders that keep recent plays out of the first few positions.
      final recency = <String, double>{};
      final recentByVideo = <String, double>{};
      final limit = min(40, recent.length);
      for (var i = 0; i < limit; i++) {
        final track = recent[i];
        final weight = (limit - i) / limit;
        recency.putIfAbsent(track.key, () => weight);
        recentByVideo.putIfAbsent(track.id, () => weight);
      }
      var best = double.infinity;
      final head = min(12, pool.length);
      for (var attempt = 0; attempt < 12; attempt++) {
        pool.shuffle(random);
        if (pool.length > 1 && pool.first.key == current) {
          final j = 1 + random.nextInt(pool.length - 1);
          final first = pool.first;
          pool[0] = pool[j];
          pool[j] = first;
        }
        var score = 0.0;
        var previousArtist = current == null
            ? 0
            : _queue![_indices[current]!].artist.mid;
        for (var i = 0; i < pool.length; i++) {
          final track = pool[i];
          if (i < head) {
            final weight = track.cid.isEmpty
                ? recentByVideo[track.id]
                : recency[track.key] ?? recency['${track.id}_'];
            score += (weight ?? 0) * (head - i) / head;
          }
          if (track.artist.mid != 0 && track.artist.mid == previousArtist) {
            score += 0.35;
          }
          previousArtist = track.artist.mid;
        }
        if (score < best) {
          best = score;
          _remaining
            ..clear()
            ..addAll(pool.map((m) => m.key));
        }
      }
    }
    return _indices[_remaining.first];
  }
}
