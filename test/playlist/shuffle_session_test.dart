import 'dart:math';

import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/features/playlist/shuffle_session.dart';
import 'package:flutter_test/flutter_test.dart';

Music track(int id, {int mid = 0, String cid = ''}) => Music(
  id: 'BV$id',
  cid: cid,
  title: 'Track $id',
  artist: Artist(mid: mid),
  album: '',
  coverUrl: '',
  audioUrl: '',
);

void main() {
  test(
    'two complete rounds, stable preload and true backward/forward traversal',
    () {
      final queue = List.generate(110, (i) => track(i, mid: i % 4 + 1));
      final session = ShuffleSession(Random(5))..sync(queue);
      var last = -1;
      for (var round = 0; round < 2; round++) {
        final visited = <int>{};
        for (var i = 0; i < queue.length; i++) {
          final next = session.next([])!;
          expect(session.next([]), next);
          expect(next, isNot(last));
          expect(visited.add(next), isTrue);
          session.select(queue[next].key);
          if (last >= 0) {
            expect(session.previous, last);
            session.rewind();
            expect(session.next([]), next);
            session.select(queue[next].key);
          }
          last = next;
        }
      }
    },
  );

  test('start mid-song, resolve a cid, edit and reorder the queue', () {
    final queue = List.generate(5, (i) => track(i));
    final session = ShuffleSession(Random(9))
      ..sync(queue)
      ..select(queue[0].key);
    final pending = queue[session.next([])!];
    final updated = [
      track(0, cid: '42'),
      ...queue.skip(1).where((m) => m != pending),
      track(99),
    ].reversed.toList();
    session.sync(updated);
    final remaining = <String>{};
    for (var i = 0; i < updated.length - 1; i++) {
      final key = updated[session.next([])!].key;
      expect(remaining.add(key), isTrue);
      session.select(key);
    }
    expect(
      remaining,
      updated.where((m) => m.id != queue[0].id).map((m) => m.key).toSet(),
    );
  });

  test('empty and single track queues', () {
    final s = ShuffleSession(Random(11))..sync([]);
    expect(s.next([]), isNull);
    final only = track(1);
    s.sync([only]);
    s.select(only.key);
    expect(s.next([]), 0);
    expect(s.previous, isNull);
  });

  test('candidate selection favors freshness and separates uploaders', () {
    final queue = List.generate(20, (i) => track(i, mid: i < 10 ? 1 : 2));
    var recentFirst = 0;
    var adjacent = 0;
    for (var seed = 0; seed < 100; seed++) {
      final s = ShuffleSession(Random(seed))..sync(queue);
      var artist = 0;
      for (var i = 0; i < queue.length; i++) {
        final n = s.next(queue.take(5).toList())!;
        if (i == 0 && n < 5) recentFirst++;
        if (artist == queue[n].artist.mid) adjacent++;
        artist = queue[n].artist.mid;
        s.select(queue[n].key);
      }
    }
    expect(recentFirst, lessThan(25));
    expect(adjacent, lessThan(900));
  });
}
