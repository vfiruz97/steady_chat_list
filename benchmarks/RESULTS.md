# Benchmark results

Budgets are from the internal specification (§14.1). Rows are added as each layer is built.

## Core store — macOS arm64, Dart 3.14.0 (JIT), 2026-11-20

`cd packages/steady_chat_list_core && dart run benchmark/store_benchmark.dart`

| Metric | Budget | Measured |
| --- | --- | --- |
| Page apply (40 items, 1,000 in memory, with eviction) — store part only | ≤ 3 ms | 0.086 ms |
| One reaction update | – | 0.7 µs |
| One incoming message | – | 0.5 µs |
| Window of 80 keys around a key | – | 7.6 µs |

## Controller, headless — macOS arm64, Flutter 3.50.1 (JIT), 2026-11-20

`cd packages/steady_chat_list && flutter test benchmark/controller_benchmark_test.dart`

| Metric | Budget | Measured |
| --- | --- | --- |
| Open cached chat at its saved position — controller part (the window is ready before `open()` returns) | same frame; build ≤ 16 ms | 0.09 ms |
| One frame with 50 incoming messages, pinned to the bottom — controller part | no dropped frames (16.6 ms) | 0.23 ms |

## Anchor stress test (milestone 3) — 2026-11-21

Random inserts, deletes and resizes above, inside and below the viewport on every frame for 10 s (600 frames). Budget: the first visible item never moves more than 1 px.

| Platform | Runs | Largest anchor movement |
| --- | --- | --- |
| Dart VM, Flutter 3.50.1 (`flutter test`) | 6 (3 seeds × rows above / below the center) | 4.5e-13 px |
| Dart VM, Flutter 3.24.4 (minimum SDK) | 6 | passes (≤ 1 px) |
| Chrome 158 (`flutter test --platform chrome`) | 6 | 4.5e-13 px |
| Android 15 emulator, API 35 (`integration_test`) | 2 | 4.5e-13 px |

```sh
cd packages/steady_chat_list && flutter test test/anchor_stress_test.dart
cd packages/steady_chat_list && flutter test --platform chrome test/anchor_stress_test.dart
cd benchmarks && flutter test integration_test/anchor_stress_test.dart -d <device>
```

## Performance (milestone 8) — 2026-11-21

`integration_test/performance_test.dart` in profile mode, a 390 × 760 list of text bubbles on a simulated server with 1,000,000 messages and 150 ms latency. "Build" is the whole UI-thread part of a frame (build, layout and paint) as the engine reports it.

### macOS arm64 (Apple silicon), Flutter 3.50.1

| Scenario | Result | Budget (§14.1) |
| --- | --- | --- |
| Fling through 5,000 messages (up to 7,200 px/s, 4,502 frames) | build p50 0.54 ms, p95 1.78 ms, max 6.4 ms; no blank frame | p95 ≤ 8 ms, none over 32 ms ✅ |
| Open a cached chat (network 5 s away) | first frame already shows the messages at the bottom; build median 6.8 ms, max 8.1 ms | same frame, ≤ 16 ms ✅ |
| Jump across 1,000,000 messages, target on the server (20 jumps) | median 570 ms, max 576 ms (150 ms of it is the request); no blank frame | ≤ 700 ms ✅ |
| Jump, target in memory (20 jumps) | median 420 ms, max 428 ms (the animation) | ≤ 450 ms ✅ |
| 50 incoming messages/s for 30 s at the bottom (1,500 messages) | build p95 2.7 ms, max 3.9 ms; 0 frames over 16 ms; still at the bottom | no dropped frames ✅ |
| 200 reaction updates/s on visible messages for 15 s (3,001 updates) | build p95 1.8 ms, max 5.5 ms; 0 frames over 16 ms | no dropped frames ✅ |
| Memory after scrolling 100,000 messages | 1,000 messages held at 2,000 and at 100,000; 80 in the window, 10 rows built; process 199 MB → 218 MB (+9.5%) | flat ±10% ✅ |

### Samsung Galaxy S24 Ultra (SM-S928B), Android 15, 120 Hz, Flutter 3.50.1

A physical phone over USB, profile mode. It is a flagship: these numbers show a fast phone, not the mid-range device of §14.1. At 120 Hz a frame has 8.3 ms.

| Scenario | Result | Budget (§14.1) |
| --- | --- | --- |
| Fling through 5,000 messages (4,128 frames) | build p50 0.96 ms, p95 2.5 ms; one frame of 17.5 ms, none over 32 ms; no blank frame | p95 ≤ 8 ms, none over 32 ms ✅ |
| Open a cached chat | first frame shows the messages; build median 9.9 ms, max 12.0 ms | same frame, ≤ 16 ms ✅ |
| Jump, target on the server (20 jumps) | median 580 ms, max 593 ms; no blank frame | ≤ 700 ms ✅ |
| Jump, target in memory (20 jumps) | median 429 ms, max 431 ms | ≤ 450 ms ✅ |
| 50 incoming messages/s for 30 s | build p95 3.1 ms, max 5.0 ms; whole frame (build + raster) max 9.6 ms | no dropped frames ✅ at 60 Hz; one frame over the 8.3 ms of 120 Hz |
| 200 reaction updates/s for 15 s | build p95 1.7 ms, max 8.5 ms; 0 builds over 16 ms; one raster spike of 37 ms | no dropped frames: one slow raster frame ⚠️ |
| Memory after scrolling 100,000 messages | 1,000 messages held throughout; process 291 MB → 295 MB (+1.4%) | flat ±10% ✅ |

The example app (profile build) was also driven on this phone: with 50 incoming messages/s and 200 reactions/s switched on while scrolled up, its on-screen counter showed 0 slow frames of the last 120 (build p95 4.5 ms, frame max 10 ms); the SQLite cache read a chat in 89 ms on its first use; after the app was force-stopped and started again it reopened on the same page with the message area pixel-identical.

### Chrome 158 on macOS arm64 (CanvasKit), Flutter 3.50.1, release build

The benchmark built as a web page (`flutter build web --release -t integration_test/performance_test.dart`) and opened in Chrome; results are read from the console. One run. A profile build is compiled with much weaker optimization on the web and is two to three times slower; its numbers are not listed.

| Scenario | Result | Budget (§14.1) |
| --- | --- | --- |
| Fling through 5,000 messages (3,888 frames) | build p50 1.5 ms, p95 6.0 ms; 43 frames over 16 ms (1.1%), 2 over 32 ms, slowest 72 ms; no blank frame | p95 ≤ 8 ms ✅, none over 32 ms ❌ |
| Open a cached chat | first frame shows the messages; build median 13.5 ms, max 14.4 ms | same frame, ≤ 16 ms ✅ |
| Jump, target on the server (20 jumps) | median 583 ms, max 586 ms; no blank frame | ≤ 700 ms ✅ |
| Jump, target in memory (20 jumps) | median 426 ms, max 436 ms | ≤ 450 ms ✅ |
| 50 incoming messages/s for 30 s | build p95 2.2 ms, max 3.8 ms; 0 frames over 16 ms | no dropped frames ✅ |
| 200 reaction updates/s for 15 s | build p95 1.3 ms, max 12.1 ms; 0 frames over 16 ms | no dropped frames ✅ |
| Memory after scrolling 100,000 messages | 1,000 messages held throughout (process memory is not readable in a browser) | flat ✅ (data held) |

The fling is where the web differs from native: two frames of 3,888 took longer than 32 ms. The storms have no slow frame, so the cost is in bringing many new rows on screen at once at fling speed (text layout in CanvasKit, and possibly garbage collection); it was not investigated further.

Two tabs sharing the Drift cache were also tried for real in this Chrome: a message sent in one tab appears in the other, once, through the shared database (the tabs' simulated servers are separate, so it can only have come from the cache).

### macOS arm64 again on Flutter 3.47.5 (Dart 3.13.4)

The repository moved from Flutter 3.50.1 to 3.47.5 for development. Same machine, same code, profile mode: no difference beyond run-to-run noise.

| Scenario | Flutter 3.50.1 | Flutter 3.47.5 |
| --- | --- | --- |
| Fling: build p50 / p95 / max | 0.54 / 1.78 / 6.4 ms | 0.52 / 1.77 / 5.9 ms |
| Open a cached chat: first-frame build median / max | 5.5 / 6.8 ms | 6.2 / 6.8 ms |
| Jumps: server max / in memory max | 571 / 421 ms | 571 / 421 ms |
| 50 incoming messages/s: build p95 / max | 2.37 / 3.5 ms | 2.36 / 3.5 ms |
| 200 reactions/s: build p95 / max | 1.41 / 6.0 ms | 1.36 / 4.6 ms |
| Memory after 100,000 scrolled | 1,000 messages; 194 → 210 MB | 1,000 messages; 187 → 209 MB |

### The fling in Chrome, before and after the fix of D116 and D117

The slow frames of the fling were traced (`BENCH fling slow frames` in the output lists the slowest frames with what they did). Two causes were in the package and are fixed: the framework built a row at every index that became free when the window shifted (about 35 rows in one frame, all far from the viewport), and skewed distance estimates made the window bounce between two positions when a page arrived.

Same Chrome, same session, old code and new code one after the other (this session was slower overall than the run in the table above, so compare the two columns with each other, not with that table):

| Fling through 5,000 messages | Before | After |
| --- | --- | --- |
| Rows built in a frame in which a page arrives | about 35 | about 13 (what the cache area needs), 2 to 5 when the page is not late |
| Build p50 / p95 | 4.2 ms / 9.0 ms | 3.4 ms / 7.0–7.4 ms |
| Frames over 16 ms | 126 of 3,435 | 33–36 of about 4,100 |
| Frames over 32 ms | 3 | 2 |

On macOS (profile) the same change took the fling from build p95 2.25 ms and max 8.9 ms to p95 1.78 ms and max 6.4 ms.

What is left in Chrome: a page that arrives late (the fling reached the edge of the loaded window first) needs about 13 rows at once to fill the cache area, at roughly 2.5 ms per row with text layout in CanvasKit; and one or two frames per run with almost nothing built that still take over 30 ms, which the package does not cause (the reaction storm shows the same with the old and the new code). "No frame over 32 ms" is therefore still not met in Chrome at this fling speed. A larger window (120 instead of 80) made no measurable difference.

### iPhone 16 Pro simulator, Flutter 3.50.1 (debug build)

Simulators cannot run profile builds, so this is a correctness run; the times are debug-mode times and are not compared with the budgets.

- Anchor stress test (10 s of random inserts, deletes and resizes every frame, twice): largest anchor movement 0.0 px and 5.7e-14 px.
- All six performance scenarios complete: no blank frame in the fling or in 40 jumps, the list stays at the bottom through 1,497 incoming messages, 1,000 messages in memory after scrolling 100,000.
- The example app builds, installs and runs (with the SQLite cache plugin).

### Android 15 emulator (API 35, arm64, on the same Mac), Flutter 3.50.1

An emulator renders without a real GPU: whole frames take about 18 ms here because of rasterization, so only the UI-thread numbers say something about the package. A physical phone was not available.

| Scenario | Result | Budget (§14.1) |
| --- | --- | --- |
| Fling through 5,000 messages (3,184 frames) | build p50 0.52 ms, p95 1.43 ms, max 4.3 ms; no blank frame | p95 ≤ 8 ms, none over 32 ms ✅ |
| Open a cached chat | first frame shows the messages; build median 1.4 ms, max 2.7 ms | same frame, ≤ 16 ms ✅ |
| Jump, target on the server (20 jumps) | median 602 ms, max 604 ms; no blank frame | ≤ 700 ms ✅ |
| Jump, target in memory (20 jumps) | median 453 ms, max 454 ms | ≤ 450 ms: 4 ms over, inside the 10% tolerance ⚠️ |
| 50 incoming messages/s for 30 s | build p95 1.2 ms, max 3.7 ms; 0 builds over 16 ms | no dropped frames ✅ (UI thread) |
| 200 reaction updates/s for 15 s | build p95 0.6 ms, max 2.0 ms; 0 builds over 16 ms | no dropped frames ✅ (UI thread) |
| Memory after scrolling 100,000 messages | 1,000 messages held throughout; process 223 MB → 242 MB (+8.5%) | flat ±10% ✅ |

The in-memory jump is an animation of fixed length (about 420 ms) plus the frames around it; on a 60 Hz emulator that lands a few milliseconds over the 450 ms budget.

### Drift cache — Dart VM, macOS arm64, SQLite file

`dart run benchmark/drift_benchmark.dart` in `packages/steady_chat_list_drift`.

| Operation | Median | Budget |
| --- | --- | --- |
| Read a page of 40 messages | 0.5 ms | ≤ 10 ms ✅ |
| Read a whole cached chat (600 messages, what `hydrate` does) | 0.9 ms | |
| Write a page of 40 with its segments | 1.3 ms | |

In Chrome (IndexedDB storage, the example app) reading a cached chat of a few hundred messages before the first frame took 24 ms warm and 148 ms on the first read after the page load, which includes starting the SQLite worker.

### Not measured

- A mid-range Android phone (the budgets of §14.1 name one; the phone measured is a flagship) and a physical iPhone.
- There is no CI yet; the command above is what a CI job would run, and it fails when a budget is exceeded by more than 10%.

## Chat list (the inbox), 10,000 chats — 2026-12-05

Targets are from the chat list investigation: one update under 1 ms and a rebuild of a view after a page of 100 under 5 ms, with 10,000 chats loaded.

### Engine — macOS arm64, Dart 3.13.4 (JIT)

`cd packages/steady_chat_list_core && dart run benchmark/chat_list_benchmark.dart`

| Metric | Target | Measured |
| --- | --- | --- |
| One update that moves a chat to the top, with the change and its steps | ≤ 1 ms | 0.18 ms |
| One update that changes a row in place | ≤ 1 ms | 0.20 ms |
| One update and the unread count of the list | ≤ 1 ms | 0.21 ms |
| The same move with three folders that look at the chat | ≤ 1 ms | 0.34 ms |
| 500 updates in one change | – | 20 ms (0.04 ms each) |
| A page of 100 arriving when 9,900 are loaded | ≤ 5 ms | 1.7 ms |
| Load 10,000 chats in 100 pages | – | 87 ms (0.87 ms a page) |
| Add a folder over 10,000 loaded chats | – | 1.9 ms |
| `indexOf` | O(1) | 0.2 µs |

The 500 updates took 51 ms before the steps of a change with several movers were counted instead of walked (a Fenwick tree in `_moveSteps`).

### Widget — macOS arm64 (Apple silicon), Flutter 3.47.5, profile build

`integration_test/chat_list_performance_test.dart`: a 390 × 760 list of rows with an avatar, two lines of text, a time and an unread badge.

| Scenario | Result | Budget |
| --- | --- | --- |
| 20 new messages a second for 6 s, 10,000 loaded | build p50 0.18 ms, p95 3.1 ms, max 4.7 ms | p95 ≤ 8 ms, none over 32 ms ✅ |
| 200 new messages a second for 6 s, 10,000 loaded | build p50 1.8 ms, p95 2.1 ms, max 8.3 ms | p95 ≤ 8 ms, none over 32 ms ✅ |
| 500 updates in one frame, ten times | build max 3.2 ms | none over 32 ms ✅ |
| Back from the background: 1,000 updates without a frame, five times | build max 6.0 ms | none over 32 ms ✅ |
| Scroll down through 5,000 chats, pages of 50 with 150 ms latency (up to 7,200 px/s) | build p50 0.5 ms, p95 2.4 ms, max 5.6 ms; no blank frame | p95 ≤ 8 ms, none over 32 ms ✅ |
| Find a chat 2,000 rows down and scroll to it (21 pages, no latency) | on screen after 260 ms; one frame of 204 ms | none ⚠️ |

- The two rows about many updates in one frame took 58 ms and 320 ms before D169: every row that came in grew from no height, so hundreds were built in the first frame.
- The scroll reached the end of what was loaded in 1,267 of 4,399 frames and waited there for the page: at this speed the list is read faster than a server with 150 ms answers. No frame was blank.
- The jump to a row far away costs about 0.1 ms for every row on the way, in one frame. It is not noticeable for some hundred rows; for thousands it is a visible pause (see the known limits in `DECISIONS.md`).

### Not measured for the chat list

- Android and iOS devices, and Chrome: only the Dart VM and macOS so far. The example was run by hand in Chrome 158 (web release build).
- Memory per chat.

