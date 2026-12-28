import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:bilimusic/core/storage/storage_path_resolver.dart';
import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/features/offline/services/offline_cache_service.dart';

/// 离线缓存下载主流程的密封测试。
///
/// 用内存 SQLite + MockClient + 临时目录替换真实依赖，覆盖：
/// 流式落盘 → 登记 → 查表 → 音质判定是否触发重下 → 删除。
void main() {
  sqfliteFfiInit();
  late Database db;
  late Directory baseDir;
  late OfflineCacheService service;

  const payload = 'FAKE-M4S-BYTES-0123456789';

  Music sampleMusic({String coverUrl = ''}) => Music(
    id: 'BV1xx411c7mD',
    cid: '12345',
    title: '晴天',
    artist: const Artist(name: '周杰伦'),
    album: '',
    coverUrl: coverUrl,
    audioUrl: '',
  );

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE downloads (
              bvid TEXT NOT NULL,
              cid TEXT NOT NULL,
              title TEXT,
              artist TEXT,
              cover_url TEXT,
              file_path TEXT NOT NULL,
              quality_id TEXT,
              file_size INTEGER DEFAULT 0,
              downloaded_at INTEGER NOT NULL,
              PRIMARY KEY (bvid, cid)
            )
          ''');
        },
      ),
    );
    baseDir = await Directory.systemTemp.createTemp('offline_cache_test');
    service = OfflineCacheService(
      httpClient: MockClient((request) async {
        // 模拟 CDN：带 Referer 才给流，否则 403。
        if (request.headers['Referer'] == null) {
          return http.Response('forbidden', 403);
        }
        return http.Response.bytes(
          Uint8List.fromList(payload.codeUnits),
          200,
          headers: {'content-length': '${payload.length}'},
        );
      }),
    );
    service.overrideForTest(db: db, baseDir: baseDir.path);
  });

  tearDown(() async {
    service.dispose();
    await db.close();
    if (baseDir.existsSync()) {
      await baseDir.delete(recursive: true);
    }
  });

  test('下载后落盘、登记、并能被查表命中', () async {
    final track = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s?sig=1',
      qualityId: '30280',
    );

    expect(track.filePath, endsWith('.m4a'));
    expect(await File(track.filePath).exists(), isTrue);
    expect(await File(track.filePath).readAsString(), payload);
    expect(track.fileSize, payload.length);
    expect(track.qualityId, '30280');

    // 文件名形如「周杰伦 - 晴天 [12345].m4a」，落在中文分桶目录 `_` 下。
    expect(p.basename(track.filePath), '周杰伦 - 晴天 [12345].m4a');
    expect(p.basename(p.dirname(track.filePath)), '_');

    final found = await service.find('BV1xx411c7mD', '12345');
    expect(found?.filePath, track.filePath);
    expect(await service.count(), 1);
    expect(await service.totalBytes(), payload.length);
  });

  test('下载时把封面地址一并登记，查表还原不丢封面', () async {
    const cover = 'https://i0.hdslb.com/bfs/archive/cover.jpg';
    final track = await service.download(
      music: sampleMusic(coverUrl: cover),
      audioUrl: 'https://cdn.example.com/x.m4s',
      qualityId: '30280',
    );

    expect(track.coverUrl, cover);
    expect((await service.find('BV1xx411c7mD', '12345'))?.coverUrl, cover);
  });

  test('重复下载同音质直接返回已有文件，不产生第二个文件', () async {
    final first = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s?sig=1',
      qualityId: '30280',
    );
    final second = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s?sig=2',
      qualityId: '30280',
    );
    expect(second.filePath, first.filePath);
    expect(await service.count(), 1);
  });

  test('重复下载时把旧记录缺失的封面地址补上，音频文件不动', () async {
    const cover = 'https://i0.hdslb.com/bfs/archive/cover.jpg';
    final first = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s',
      qualityId: '30280',
    );
    expect(first.coverUrl, isEmpty);

    final second = await service.download(
      music: sampleMusic(coverUrl: cover),
      audioUrl: 'https://cdn.example.com/x.m4s',
      qualityId: '30280',
    );

    expect(second.filePath, first.filePath);
    expect(second.coverUrl, cover);
    expect((await service.find('BV1xx411c7mD', '12345'))?.coverUrl, cover);
  });

  test('HTTP 非 200 时不留下 .part 残片，也不写库', () async {
    // 换成一个只回 403 的客户端：模拟 CDN 拒绝（签名过期/缺少 Referer）。
    final failing = OfflineCacheService(
      httpClient: MockClient((_) async => http.Response('forbidden', 403)),
    );
    failing.overrideForTest(db: db, baseDir: baseDir.path);
    addTearDown(failing.dispose);

    await expectLater(
      failing.download(
        music: sampleMusic(),
        audioUrl: 'https://cdn.example.com/x.m4s',
        qualityId: '30280',
      ),
      throwsA(anything),
    );
    expect(await service.count(), 0);
    final leftovers = baseDir
        .listSync(recursive: true)
        .where((e) => e.path.endsWith('.part'));
    expect(leftovers, isEmpty);
  });

  test('升值重下不会留下孤儿文件：旧文件被删，表只指向新文件', () async {
    final low = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s',
      qualityId: '30216',
    );
    // 用 replace 强制重下更高音质（服务内部走 replaceFromFile 分支）
    final high = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s',
      qualityId: '30280',
      replace: true,
    );

    expect(high.filePath, isNot(low.filePath));
    expect(await File(low.filePath).exists(), isFalse, reason: '旧文件应被清理');
    expect(await File(high.filePath).exists(), isTrue);
    expect(await service.count(), 1);
    expect(
      (await service.find('BV1xx411c7mD', '12345'))?.filePath,
      high.filePath,
    );
  });

  test('持久化已有文件（命中临时缓存的路径）会从源文件改名过来', () async {
    final source = File(p.join(baseDir.path, 'cache-hit.m4s'));
    await source.writeAsString(payload);
    const cover = 'https://i0.hdslb.com/bfs/archive/cover.jpg';

    final track = await service.persistFromFile(
      music: sampleMusic(coverUrl: cover),
      sourcePath: source.path,
      qualityId: '30232',
    );

    expect(track, isNotNull);
    expect(await File(track!.filePath).readAsString(), payload);
    expect(track.coverUrl, cover, reason: '封面地址要跟音频一起入表');
    // 同盘 rename 会把源文件移走（临时缓存不必再留一份）。
    expect(await source.exists(), isFalse);
    expect(await service.count(), 1);
  });

  test('删除记录会同时删掉文件；文件被外部删掉时查表返回 null 并清记录', () async {
    final track = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s',
      qualityId: '30280',
    );
    await service.remove('BV1xx411c7mD', '12345');
    expect(await File(track.filePath).exists(), isFalse);
    expect(await service.count(), 0);

    // 再来一次：这次手动删文件，模拟用户在资源管理器里清理
    final again = await service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/x.m4s',
      qualityId: '30280',
    );
    await File(again.filePath).delete();
    expect(await service.find('BV1xx411c7mD', '12345'), isNull);
    expect(await service.count(), 0);
  });

  test('刷新时保留正在写的文件，下载继续并登记完整内容', () async {
    final halfReceived = Completer<void>();
    final resume = Completer<void>();
    Stream<List<int>> chunks() async* {
      yield [1, 2];
      await resume.future;
      yield [3, 4];
    }

    service.overrideForTest(
      db: db,
      baseDir: baseDir.path,
      httpClient: _StreamingClient(chunks()),
    );
    final transfer = service.download(
      music: sampleMusic(),
      audioUrl: 'https://cdn.example.com/live',
      qualityId: '30280',
      onProgress: (p) {
        if (p.received == 2 && !halfReceived.isCompleted) {
          halfReceived.complete();
        }
      },
    );
    try {
      await halfReceived.future;
      late File active;
      // A progress callback is delivered before IOSink necessarily writes its
      // buffered bytes. Wait for the first chunk to really exist on disk.
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      await Future.doWhile(() async {
        for (final file
            in baseDir.listSync(recursive: true).whereType<File>()) {
          if (await file.length() >= 2) {
            active = file;
            return false;
          }
        }
        if (DateTime.now().isAfter(deadline)) {
          fail('first chunk was not written');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return true;
      });
      // A stalled but still live transfer must survive even the stale-age test.
      await active.setLastModified(
        DateTime.now().subtract(const Duration(days: 3)),
      );
      expect(await service.purgeMissing(), 0);
      expect(await active.exists(), isTrue);
    } finally {
      resume.complete();
      final track = await transfer;
      expect(await File(track.filePath).readAsBytes(), [1, 2, 3, 4]);
      expect(await service.count(), 1);
    }
  });

  test('中途取消只移除本次临时文件，不覆盖或删除同名友邻文件', () async {
    final music = sampleMusic();
    final stem = OfflineCacheService.buildFileName(music, music.cid);
    final otherFile = File(
      p.join(
        baseDir.path,
        OfflineCacheService.bucketOf(stem),
        '$stem.m4a.part',
      ),
    );
    await otherFile.parent.create(recursive: true);
    await otherFile.writeAsString('another download');
    service.overrideForTest(
      db: db,
      baseDir: baseDir.path,
      httpClient: _StreamingClient(
        Stream.fromIterable([
          [1, 2],
          [3, 4],
        ]),
      ),
    );

    await expectLater(
      service.download(
        music: music,
        audioUrl: 'https://cdn.example.com/cancel',
        qualityId: '30280',
        onProgress: (_) => service.cancel(music.id, music.cid),
      ),
      throwsA(anything),
    );

    expect(await service.count(), 0);
    expect(service.isDownloading(music.id, music.cid), isFalse);
    expect(await otherFile.readAsString(), 'another download');
    expect(
      baseDir.listSync(recursive: true).whereType<File>().map((f) => f.path),
      [otherFile.path],
    );
  });

  test('仅清理专用暂存目录的旧残片和根探针，保留其他文件', () async {
    final old = DateTime.now().subtract(const Duration(days: 3));
    Future<File> makeFile(String relative, {bool stale = true}) async {
      final file = File(p.join(baseDir.path, relative));
      await file.parent.create(recursive: true);
      await file.writeAsString('retain bytes');
      if (stale) await file.setLastModified(old);
      return file;
    }

    final probe = await makeFile(StoragePathResolver.probeFileName);
    await probe.writeAsString('probe');
    await probe.setLastModified(old);
    final stale = await makeFile(
      '.bilimusic-incomplete/download-123-456-0.part',
    );
    final keep = [
      await makeFile(
        '.bilimusic-incomplete/download-123-456-1.part',
        stale: false,
      ),
      await makeFile('.bilimusic-incomplete/unrelated.part'),
      await makeFile('other/app.part'),
      await makeFile('other/${StoragePathResolver.probeFileName}'),
      // Old-version audio sidecars are indistinguishable from another app's.
      await makeFile('_/some.m4a.part'),
    ];

    expect(await service.purgeTempFiles(), 2);
    expect(await probe.exists(), isFalse);
    expect(await stale.exists(), isFalse);
    // A file with the legacy probe name but unrelated bytes is not ours.
    await probe.writeAsString('other');
    await probe.setLastModified(old);
    expect(await service.purgeTempFiles(), 0);
    expect(await probe.readAsString(), 'other');
    for (final file in keep) {
      expect(await file.readAsString(), 'retain bytes', reason: file.path);
    }
  });

  test(
    '不跟随指向其他目录的暂存符号链接',
    () async {
      final elsewhere = await Directory.systemTemp.createTemp(
        'unrelated_music',
      );
      addTearDown(() => elsewhere.delete(recursive: true));
      final unrelated = File(p.join(elsewhere.path, 'download-123-456-0.part'));
      await unrelated.writeAsString('elsewhere');
      await unrelated.setLastModified(
        DateTime.now().subtract(const Duration(days: 3)),
      );
      await Link(p.join(baseDir.path, '.bilimusic-incomplete'))
          .create(elsewhere.path);

      expect(await service.purgeTempFiles(), 0);
      expect(await unrelated.readAsString(), 'elsewhere');
    },
    skip: Platform.isWindows
        ? 'Creating symlinks requires an elevated Windows test host'
        : false,
  );
}

class _StreamingClient extends http.BaseClient {
  _StreamingClient(this.chunks);
  final Stream<List<int>> chunks;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(chunks, 200, contentLength: 4);
}
