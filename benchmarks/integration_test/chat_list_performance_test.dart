// Frame times of the chat list (the inbox) with 10,000 chats. Run in
// profile mode on a device, emulator or desktop:
//
//   flutter drive --profile -d <device> \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/chat_list_performance_test.dart
//
// Every scenario prints one BENCH line; all of them are also reported to
// the driver (build/integration_response_data.json). Budgets are asserted
// only in profile and release builds: debug builds are several times
// slower.
//
// ignore_for_file: avoid_print
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:steady_chat_list/chat_list.dart';

/// The allowed regression over a budget.
const double slack = 1.1;

final Map<String, Object?> report = {};

const _count = 10000;

const _phrases = [
  'ok',
  'see you tomorrow',
  'can we talk about it after the call?',
  'please have a look when you have time, there is no rush at all',
];

@immutable
class _Chat {
  const _Chat(this.number, this.order, {this.unread = 0});

  final int number;
  final int order;
  final int unread;

  String get id => 'c$number';
}

class _Adapter extends ChatListAdapter<_Chat> {
  const _Adapter();

  @override
  String idOf(_Chat chat) => chat.id;

  @override
  int orderOf(_Chat chat) => chat.order;

  @override
  int unreadCountOf(_Chat chat) => chat.unread;

  @override
  bool equals(_Chat a, _Chat b) => a.order == b.order && a.unread == b.unread;
}

/// Pages 10,000 chats, newest first.
class _Server implements ChatListSource<_Chat> {
  _Server({this.latency = Duration.zero});

  final Duration latency;
  final List<_Chat> chats = [
    for (var i = _count; i >= 1; i--) _Chat(i, i * 10, unread: i % 4),
  ];

  @override
  Future<ChatsPage<_Chat>> fetchPage(ChatsPageRequest request) async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    final from = request.cursor as int? ?? 0;
    final to = from + request.limit;
    return ChatsPage(
      chats: chats.sublist(from, to > chats.length ? chats.length : to),
      nextCursor: to < chats.length ? to : null,
    );
  }

  @override
  Stream<ChatListUpdate<_Chat>> get updates => const Stream.empty();

  @override
  Future<List<_Chat>?> fetchChats(List<String> ids) async => null;
}

/// A realistic row: avatar, title, last message, time and unread badge.
class _Row extends StatelessWidget {
  const _Row(this.chat);

  final _Chat chat;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 68,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: Color(0xFF3366CC + chat.number % 7 * 0x111100),
                shape: BoxShape.circle,
              ),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Text(
                    '${chat.number % 10}',
                    style: const TextStyle(color: Color(0xFFFFFFFF)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Chat number ${chat.number}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF000000),
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    _phrases[chat.order % _phrases.length],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF666666),
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const Text(
                  '12:34',
                  style: TextStyle(color: Color(0xFF777777), fontSize: 11),
                ),
                if (chat.unread > 0)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF3366CC),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        '${chat.unread}',
                        style: const TextStyle(
                          color: Color(0xFFFFFFFF),
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Bench {
  _Bench(this.tester, {Duration latency = Duration.zero, int pageSize = 100})
      : server = _Server(latency: latency) {
    engine = ChatListEngine<_Chat>(
      source: server,
      adapter: const _Adapter(),
      config: ChatListConfig(pageSize: pageSize),
    );
  }

  final WidgetTester tester;
  final _Server server;
  late final ChatListEngine<_Chat> engine;
  final ChatListScrollController scroll = ChatListScrollController();
  final List<FrameTiming> _timings = [];
  int _order = _count * 10;

  ChatFolderView<_Chat> get view => engine.view(ChatListId.main);

  Widget app() => Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFFFFFFFF),
          child: Center(
            // A phone-sized list on every platform.
            child: SizedBox(
              width: 390,
              height: 760,
              child: ChatListBuilder<_Chat>(
                engine: engine,
                controller: scroll,
                itemBuilder: (context, chat) => _Row(chat),
              ),
            ),
          ),
        ),
      );

  ScrollPosition get position =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  int get rows => find.byType(_Row).evaluate().length;

  /// A new message in chat [number]: it goes to the top.
  void message(int number) {
    final chat = server.chats.firstWhere((c) => c.number == number);
    final next = _Chat(number, _order += 10, unread: chat.unread + 1);
    server.chats
      ..remove(chat)
      ..insert(0, next);
    engine.apply(ChatsUpserted([next]));
  }

  Future<void> wait(Duration time) async {
    final end = DateTime.now().add(time);
    while (DateTime.now().isBefore(end)) {
      await tester.pump();
    }
  }

  /// Starts collecting frame timings (after flushing older ones).
  Future<void> startFrames() async {
    await _flush();
    _timings.clear();
    SchedulerBinding.instance.addTimingsCallback(_timings.addAll);
  }

  /// Stops collecting and returns the statistics of the frames in between.
  Future<Map<String, Object?>> stopFrames() async {
    await _flush();
    SchedulerBinding.instance.removeTimingsCallback(_timings.addAll);
    double ms(Duration d) => d.inMicroseconds / 1000;
    final builds = [for (final t in _timings) ms(t.buildDuration)]..sort();
    final totals = [
      for (final t in _timings) ms(t.buildDuration + t.rasterDuration),
    ]..sort();
    double at(List<double> sorted, double q) =>
        sorted.isEmpty ? 0 : sorted[((sorted.length - 1) * q).round()];
    double round(double v) => (v * 100).round() / 100;
    return {
      'frames': _timings.length,
      'build_p50_ms': round(at(builds, 0.5)),
      'build_p95_ms': round(at(builds, 0.95)),
      'build_max_ms': round(at(builds, 1)),
      'frame_p95_ms': round(at(totals, 0.95)),
      'frame_max_ms': round(at(totals, 1)),
      'over_16ms': builds.where((b) => b > 16.7).length,
      'over_32ms': builds.where((b) => b > 32).length,
    };
  }

  // The engine reports timings in batches (once a second in debug, every
  // 100 ms in profile).
  Future<void> _flush() => wait(const Duration(milliseconds: 1300));

  Future<void> dispose() async {
    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
    engine.dispose();
    await wait(const Duration(milliseconds: 100));
  }
}

void record(String name, Map<String, Object?> result) {
  report[name] = result;
  print('BENCH $name: $result');
}

/// Budgets hold for optimized builds only.
void budget(bool ok, String what) {
  if (kDebugMode) return;
  expect(ok, isTrue, reason: 'budget exceeded: $what');
}

/// `--dart-define=ONLY=storm` runs only the scenarios whose name contains
/// the text.
const String only = String.fromEnvironment('ONLY');

bool skipped(String name) => only.isNotEmpty && !name.contains(only);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  tearDownAll(() {
    report['mode'] = kDebugMode
        ? 'debug'
        : kProfileMode
            ? 'profile'
            : 'release';
    report['platform'] = kIsWeb ? 'web' : defaultTargetPlatform.name;
    binding.reportData = report;
  });

  testWidgets('storm: 20 and 200 new messages a second, 10,000 chats loaded',
      (tester) async {
    if (skipped('storm')) return;
    final b = _Bench(tester);
    await b.engine.start();
    await b.view.loadAll();
    expect(b.view.chats, hasLength(_count));
    await tester.pumpWidget(b.app());
    await b.wait(const Duration(seconds: 1));

    for (final perSecond in [20, 200]) {
      await b.startFrames();
      var sent = 0;
      // Chats from all over the list, also far below the screen.
      final timer = Timer.periodic(
        Duration(microseconds: 1000000 ~/ perSecond),
        (_) => b.message(1 + (sent++ * 7919) % _count),
      );
      await b.wait(const Duration(seconds: 6));
      timer.cancel();
      // The row animations end.
      await b.wait(const Duration(milliseconds: 400));
      final result = await b.stopFrames()
        ..['messages'] = sent
        ..['rows_built'] = b.rows;
      record('storm_${perSecond}_per_second', result);
      budget(
        (result['build_p95_ms']! as double) <= 8 * slack,
        'storm $perSecond/s p95',
      );
      budget(result['over_32ms'] == 0, 'storm $perSecond/s: a frame > 32 ms');
      expect(b.view.chats, hasLength(_count));
      expect(b.rows, lessThan(40), reason: 'rows off screen were built');
    }
    await b.dispose();
  });

  testWidgets('one frame with 500 updates, 10,000 chats loaded',
      (tester) async {
    if (skipped('burst')) return;
    final b = _Bench(tester);
    await b.engine.start();
    await b.view.loadAll();
    await tester.pumpWidget(b.app());
    await b.wait(const Duration(seconds: 1));
    await b.startFrames();
    const bursts = 10;
    for (var burst = 0; burst < bursts; burst++) {
      for (var i = 0; i < 500; i++) {
        b.message(1 + ((burst * 500 + i) * 7919) % _count);
      }
      await b.wait(const Duration(milliseconds: 500));
    }
    final result = await b.stopFrames()
      ..['bursts'] = bursts;
    record('burst_500_updates', result);
    budget(result['over_32ms'] == 0, 'burst: a frame over 32 ms');
    await b.dispose();
  });

  testWidgets('back from the background: 1,000 updates came without a frame',
      (tester) async {
    if (skipped('resume')) return;
    final b = _Bench(tester);
    await b.engine.start();
    await b.view.loadAll();
    await tester.pumpWidget(b.app());
    await b.wait(const Duration(seconds: 1));
    await b.startFrames();
    const rounds = 5;
    for (var round = 0; round < rounds; round++) {
      // One message per turn of the event loop, and no frame in between.
      for (var i = 0; i < 1000; i++) {
        b.message(1 + ((round * 1000 + i) * 7919) % _count);
        await Future<void>.delayed(Duration.zero);
      }
      await b.wait(const Duration(milliseconds: 500));
    }
    final result = await b.stopFrames()
      ..['rounds'] = rounds;
    record('resume_after_1000_updates', result);
    budget(result['over_32ms'] == 0, 'resume: a frame over 32 ms');
    await b.dispose();
  });

  testWidgets('scroll down through 5,000 chats with paging', (tester) async {
    if (skipped('scroll')) return;
    final b = _Bench(
      tester,
      latency: const Duration(milliseconds: 150),
      pageSize: 50,
    );
    unawaited(b.engine.start());
    await tester.pumpWidget(b.app());
    await b.wait(const Duration(seconds: 1));
    await b.startFrames();
    final watch = Stopwatch()..start();
    var frames = 0;
    var blank = 0;
    var atEnd = 0;
    // 30 px per frame, then faster up to 120 px (7,200 px/s at 60 fps).
    while (b.view.chats.length < 5000) {
      final speed = (30 + frames ~/ 4).clamp(30, 120).toDouble();
      final position = b.position;
      if (position.pixels >= position.maxScrollExtent) atEnd++;
      position.jumpTo(
        (position.pixels + speed)
            .clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      await tester.pump();
      if (b.rows == 0) blank++;
      frames++;
      if (watch.elapsed > const Duration(minutes: 4)) break;
    }
    final result = await b.stopFrames()
      ..['seconds'] = watch.elapsed.inSeconds
      ..['chats_loaded'] = b.view.chats.length
      ..['blank_frames'] = blank
      ..['frames_waiting_at_the_end'] = atEnd
      ..['rows_built'] = b.rows;
    record('scroll_5000', result);
    budget((result['build_p95_ms']! as double) <= 8 * slack, 'scroll p95');
    budget(result['over_32ms'] == 0, 'scroll: a frame over 32 ms');
    expect(blank, 0);
    await b.dispose();
  });

  testWidgets('find a chat 2,000 rows down and scroll to it', (tester) async {
    if (skipped('find')) return;
    final b = _Bench(tester, pageSize: 100);
    unawaited(b.engine.start());
    await tester.pumpWidget(b.app());
    await b.wait(const Duration(seconds: 1));
    await b.startFrames();
    final watch = Stopwatch()..start();
    final found = await tester.runAsync(
      () => b.scroll.scrollToChat(
        'c${_count - 2000}',
        maxPages: 30,
        duration: Duration.zero,
      ),
    );
    final micros = watch.elapsedMicroseconds;
    await b.wait(const Duration(milliseconds: 200));
    expect(found, isTrue);
    expect(find.text('Chat number ${_count - 2000}'), findsOneWidget);
    final result = await b.stopFrames()
      ..['ms_until_shown'] = (micros / 100).round() / 10
      ..['chats_loaded'] = b.view.chats.length;
    record('find_2000_down', result);
    await b.dispose();
  });
}
