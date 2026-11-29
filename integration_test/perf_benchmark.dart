// 性能基准：应用照常运行，只把服务器、音频和图片换成假的；进一个正在播放的房间，
// 依次停留、滚动和切换页面，每段打一行 `PERF {...}`，跑完退出。不连任何服务器。
//
// 用的是应用自己的绑定，帧只在应用要时才出；测试绑定会在每帧之后再要一帧，
// 测出的帧率不真实。
//
//   flutter build linux --profile -t integration_test/perf_benchmark.dart
//   flutter build apk --profile -t integration_test/perf_benchmark.dart
//
// 把输出交给 `dart run tool/perf_summary.dart <日志>` 列成表。
import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:alisten/app/app.dart';
import 'package:alisten/app/router.dart';
import 'package:alisten/core/realtime/room_transport.dart';
import 'package:alisten/domain/member/member.dart';
import 'package:alisten/domain/playback/lrc.dart';
import 'package:alisten/domain/room/room.dart';
import 'package:alisten/domain/track/track.dart';
import 'package:alisten/features/chat/index.dart';
import 'package:alisten/features/lyrics/index.dart';
import 'package:alisten/features/queue/index.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart' show find;
import 'package:go_router/go_router.dart';

import '../test/app/app_test_harness.dart';
import '../test/core/cache/cover_cache_test_doubles.dart';
import '../test/domain/room/room_fixtures.dart';
import '../test/features/lobby/lobby_test_doubles.dart';
import '../test/features/playback/playback_test_doubles.dart';
import '../test/features/room/room_test_doubles.dart';

const _steady = Duration(seconds: 8);
const _startedAtMs = 1000000;
const _coverCount = 8;

// 60 Hz 一帧的时长。
const _budgetUs = 16667;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final covers = <String, Uint8List>{
    for (var i = 0; i < _coverCount; i++) _coverUrl(i): await _cover(i),
  };
  final rooms = FakeRoomTransportFactory();
  final container = ProviderContainer(
    overrides: [
      ...await alistenAppOverrides(
        api: FakeAlistenApi()
          ..rooms = [roomListing(id: testRoomId, slug: 'listen')],
        credentials: FakeCredentialStore()
          ..tickets[testRoomId] = 'saved-ticket',
        rooms: rooms,
        engine: FakeAudioEngine(
          now: () => DateTime.now().millisecondsSinceEpoch,
        ),
        coverCache: FakeCoverCache(covers: covers),
      ),
      lyricsProvider.overrideWithValue(_lyrics()),
    ],
  );
  runApp(
    UncontrolledProviderScope(container: container, child: const AlistenApp()),
  );
  try {
    await _run(container.read(routerProvider), rooms);
  } on Object catch (error, stack) {
    debugPrint('PERF_FAILED $error\n$stack');
  }
  debugPrint('PERF_DONE');
  exit(0);
}

Future<void> _run(GoRouter router, FakeRoomTransportFactory rooms) async {
  await _wait(const Duration(seconds: 3));
  await _record('lobby_idle', () => _wait(_steady));

  router.go('/r/listen');
  await _wait(const Duration(seconds: 1));
  _enter(rooms.last);
  // 封面解码、取色和入场动画走完。
  await _wait(const Duration(seconds: 3));
  await _record('room', () => _wait(_steady));

  router.go('/r/listen/lyrics');
  await _wait(const Duration(seconds: 2));
  await _record('lyrics', () => _wait(_steady));

  router.go('/r/listen/queue');
  await _wait(const Duration(seconds: 2));
  await _record('queue_scroll', () => _scrollAround(QueueView));

  router.go('/r/listen/chat');
  await _wait(const Duration(seconds: 2));
  await _record('chat_scroll', () => _scrollAround(ChatView));

  router.go('/r/listen');
  await _wait(const Duration(seconds: 2));
  await _record('transitions', () async {
    for (var i = 0; i < 3; i++) {
      router.go('/');
      await _wait(const Duration(milliseconds: 1500));
      router.go('/settings');
      await _wait(const Duration(milliseconds: 1500));
      router.go('/r/listen');
      await _wait(const Duration(milliseconds: 1500));
    }
  });

  router.go('/');
  await _wait(const Duration(seconds: 2));
  await _record('lobby_playing', () => _wait(_steady));
}

void _enter(FakeRoomTransport transport) {
  final members = [testMember, for (var i = 0; i < 30; i++) _member(i)];
  transport.emitHello(
    testRoomSnapshot().copyWith(
      term: 1,
      seq: 1,
      room: const RoomInfo(
        id: testRoomId,
        name: '一起听',
        description: '',
        kind: RoomKind.ephemeral,
        capacity: 64,
      ),
      nowPlaying: NowPlaying(
        entry: _entry(0),
        mediaUrl: '/media/netease/track-0',
        startedAtMs: _startedAtMs,
        durationMs: 600000,
        gain: 1,
        lyric: '',
      ),
      items: [for (var i = 1; i <= 80; i++) _entry(i)],
      members: members,
      onlineCount: members.length,
    ),
    _startedAtMs + 30000,
  );
  for (var seq = 2; seq <= 150; seq++) {
    transport.emit(
      RoomEventReceived(
        ChatMessageEvent(
          term: 1,
          seq: seq,
          member: members[seq % members.length],
          content: seq.isEven ? '第 $seq 条消息' : '第 $seq 条消息，稍微长一点，在窄的面板里会换行显示',
          sentAtMs: _startedAtMs + seq * 1000,
        ),
      ),
    );
  }
}

Future<void> _wait(Duration duration) => Future<void>.delayed(duration);

/// 打一行 [action] 期间出帧的数量和构建、光栅化耗时（毫秒）。
Future<void> _record(String scenario, Future<void> Function() action) async {
  final timings = <ui.FrameTiming>[];
  void collect(List<ui.FrameTiming> batch) => timings.addAll(batch);
  // 之前的帧要先报完，不算进这一段。
  await _wait(const Duration(seconds: 1));
  SchedulerBinding.instance.addTimingsCallback(collect);
  final start = Timeline.now;
  await action();
  final end = Timeline.now;
  // 引擎成批上报帧耗时。
  await _wait(const Duration(milliseconds: 1500));
  SchedulerBinding.instance.removeTimingsCallback(collect);
  final inside = [
    for (final timing in timings)
      if (timing.timestampInMicroseconds(ui.FramePhase.vsyncStart)
          case final vsync when vsync >= start && vsync <= end)
        timing,
  ];
  final build = [for (final t in inside) t.buildDuration.inMicroseconds];
  final raster = [for (final t in inside) t.rasterDuration.inMicroseconds];
  final seconds = (end - start) / Duration.microsecondsPerSecond;
  debugPrint(
    'PERF ${jsonEncode({
      'scenario': scenario,
      'seconds': seconds,
      'frames': inside.length,
      'build': _stats(build),
      'raster': _stats(raster),
      'over_budget': [for (var i = 0; i < inside.length; i++)
        if (build[i] + raster[i] > _budgetUs) i].length,
    })}',
  );
}

Map<String, double> _stats(List<int> micros) {
  if (micros.isEmpty) return const {};
  final sorted = [...micros]..sort();
  double at(double share) =>
      sorted[math.min(sorted.length - 1, (sorted.length * share).floor())] /
      1000;
  return {
    'avg': sorted.reduce((a, b) => a + b) / sorted.length / 1000,
    'p90': at(0.9),
    'p99': at(0.99),
    'max': sorted.last / 1000,
  };
}

/// 在 [view] 的列表上快速上下划几次，与手指一样经手势识别。
Future<void> _scrollAround(Type view) async {
  final scrollable = find
      .descendant(of: find.byType(view), matching: find.byType(Scrollable))
      .evaluate()
      .firstOrNull;
  final box = scrollable?.renderObject;
  if (box is! RenderBox) {
    debugPrint('PERF_SKIPPED no list in $view');
    return;
  }
  final centre = box.localToGlobal(box.size.center(Offset.zero));
  final viewId = View.of(scrollable!).viewId;
  for (var i = 0; i < 3; i++) {
    await _fling(centre, const Offset(0, -500), viewId);
    await _wait(const Duration(milliseconds: 1500));
    await _fling(centre, const Offset(0, 500), viewId);
    await _wait(const Duration(milliseconds: 1500));
  }
}

var _pointer = 1000;

Future<void> _fling(Offset from, Offset by, int viewId) async {
  const steps = 10;
  const step = Duration(milliseconds: 8);
  final pointer = _pointer++;
  final clock = Stopwatch()..start();
  void send(PointerEvent event) =>
      GestureBinding.instance.handlePointerEvent(event);
  send(
    PointerDownEvent(
      viewId: viewId,
      pointer: pointer,
      position: from,
      timeStamp: clock.elapsed,
    ),
  );
  var at = from;
  for (var i = 1; i <= steps; i++) {
    await _wait(step);
    final next = from + by * (i / steps);
    send(
      PointerMoveEvent(
        viewId: viewId,
        pointer: pointer,
        position: next,
        delta: next - at,
        timeStamp: clock.elapsed,
      ),
    );
    at = next;
  }
  send(
    PointerUpEvent(
      viewId: viewId,
      pointer: pointer,
      position: at,
      timeStamp: clock.elapsed,
    ),
  );
}

String _coverUrl(int index) => 'https://example.com/cover-$index.jpg';

/// 有色块和细节的方图，解码和取色的开销与真实封面相当。
Future<Uint8List> _cover(int seed) async {
  const size = 600.0;
  final random = math.Random(seed);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  Color color() => HSVColor.fromAHSV(
    1,
    random.nextDouble() * 360,
    0.4 + random.nextDouble() * 0.5,
    0.4 + random.nextDouble() * 0.6,
  ).toColor();
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, size, size),
    Paint()..color = color(),
  );
  for (var i = 0; i < 40; i++) {
    canvas.drawCircle(
      Offset(random.nextDouble() * size, random.nextDouble() * size),
      20 + random.nextDouble() * 160,
      Paint()..color = color().withValues(alpha: 0.7),
    );
  }
  final image = await recorder.endRecording().toImage(
    size.toInt(),
    size.toInt(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// 逐字歌词，一半的行带翻译。
List<LyricLine> _lyrics() {
  const wordsPerLine = 8;
  const wordMs = 450;
  const lineMs = 4000;
  return [
    for (var line = 0; line < 50; line++)
      LyricLine(
        timeMs: line * lineMs,
        endMs: line * lineMs + wordsPerLine * wordMs,
        text: List.generate(wordsPerLine, (w) => '词$w').join(),
        words: [
          for (var w = 0; w < wordsPerLine; w++)
            LyricWord(
              startMs: line * lineMs + w * wordMs,
              durationMs: wordMs,
              text: '词$w',
            ),
        ],
        translation: line.isEven ? 'Line $line of the translated lyric' : null,
      ),
  ];
}

Member _member(int index) =>
    Member(id: 'member-$index', name: '听众 $index', avatarHash: 'hash-$index');

QueueEntry _entry(int index) => QueueEntry(
  id: 'entry-$index',
  track: Track(source: TrackSource.netease, id: 'track-$index'),
  meta: TrackMeta(
    title: '队列里的第 $index 首歌',
    artist: '歌手 ${index % 7}',
    album: '专辑',
    coverUrl: _coverUrl(index % _coverCount),
    pageUrl: 'https://example.com/track-$index',
    durationMs: 200000,
  ),
  requestedBy: _member(index % 12),
  auto: false,
  likes: index % 3,
  status: QueueEntryStatus.ready,
);
