# Notes for AI coding assistants

**Using the package in an app?** Read [packages/steady_chat_list/AI_GUIDE.md](packages/steady_chat_list/AI_GUIDE.md). It is the rule list for writing code with `steady_chat_list`.

**Changing this repository?** Read this page, then [CONTRIBUTING.md](CONTRIBUTING.md) for the commands and the code rules.

## What this package is for

- A message list for chat apps that never moves under the reader: paging, new messages, edits and jumps keep the visible message where it is.
- Since 0.2 also the chat list (the inbox): the list of conversations, with paging, live updates, pins, folders and animated rows.
- It is published on pub.dev and used in a production app. A regression reaches real users with the next release.
- It must stay simple to use and fit any chat app. When a change makes the public API harder to use, look for another way first.

## Hard limits

- Three packages under `packages/`, linked with `pubspec_overrides.yaml`. Do not turn the repo into a pub workspace.
- `steady_chat_list_core` is pure Dart. Do not import Flutter there.
- Minimum SDK is Dart 3.5 / Flutter 3.24. Do not use newer language features or APIs, even if your installed SDK accepts them.
- No Material or Cupertino imports in the packages, no `dynamic`, no global singletons, no `ListView(reverse: true)`.
- Do not infer that two messages are neighbours from their ids. Only a server page proves it.
- Do not call app callbacks during build or layout.
- Every public symbol has a dartdoc comment with a short example.

## Two lists, kept apart

- The message list and the chat list share a package and nothing else. The chat list lives in `lib/src/chat_list/` of the core and of the Flutter package, behind its own libraries: `package:steady_chat_list_core/chat_list.dart` and `package:steady_chat_list/chat_list.dart`. Its tests are in `test/chat_list/` of each package, with their own `support.dart`.
- The main libraries (`steady_chat_list.dart`, `steady_chat_list_core.dart`) export nothing of the chat list, and chat list code imports nothing of the message list. `test/chat_list/isolation_test.dart` in both packages checks it. Do not weaken it: apps in production import the main library, and a new name there can clash with theirs.
- A change for the chat list must not touch a file of the message list, and the other way round. If one seems to need the other, stop and ask.
- The chat list has its own section in `DECISIONS.md` (from D124) and its own rules in `AI_GUIDE.md` (I1 to I15).
- The chat list uses one `GlobalKey` for every built row, so a row keeps its state when it moves (D164). The rule against a `GlobalKey` per item in `CONTRIBUTING.md` is for the message list.

## How to add a feature

1. **Check the plan against the code first.** A specification, also one written by an assistant, is a claim. Compare it with what the package does and with what apps already use, write down where they differ, and agree on the differences before the first line.
2. **Decide what the feature may touch.** A new kind of thing gets its own folder and its own library, like the chat list. Start with the isolation test: the main libraries export nothing new, and the new code imports nothing it should not.
3. **Pick names that cannot clash.** Apps import the whole library. Look for the name in the apps that use the package before you take a common one.
4. **Small steps, one commit each.** Every step ends with its tests and with `tool/check.sh` passing. Run `BASE=develop tool/check.sh` and read the list of existing files that differ: for a new feature it should list none of the existing sources and tests.
5. **Tests in the same step, with real shapes** (see the next section). Run `COVERAGE=1 tool/check.sh`: delete code no test can reach instead of leaving it.
6. **Run it on the minimum SDK** before the feature is done: `MIN_FLUTTER=<path to Flutter 3.24>/bin tool/check.sh`. The analyzer of a new SDK accepts APIs the old one does not have.
7. **Benchmark before you write the docs.** The chat list passed all its tests and still had a frame of 58 ms and one of 320 ms; the benchmark found both. Put the numbers in `benchmarks/RESULTS.md`, also the ones that are not good.
8. **Run the example in a browser**, click through the new pages, and say that you did.
9. **Docs, changelogs and the version last**, when the API has stopped moving: both READMEs, `AI_GUIDE.md`, this file and `CONTRIBUTING.md` if the layout or a rule changed, the four changelogs. Compile every snippet before you write it down; `tool/doc_snippets.sh` checks only the complete programs.
10. **Say what is not done.** What was not run on a device, what is slow, what the feature does not do yet: in the changelog and in the known weak spots below.

## How to fix a bug

1. **Reproduce it in a test first.** Write the failing test before touching the code, and see it fail for the reported reason. `packages/steady_chat_list/test/support/` has `ListHarness` (a real `MessageListView`), `FakeChatServer` and `FakeViewport`.
2. **Use real shapes in the test.** Bugs found so far came from rows of different heights, several messages in one second, a short history, state left from an earlier open, and rows added in the same frame as a scroll. Fixed 50 px rows and one message per second hide them.
3. **Assert every frame, not only the end.** For anything that scrolls, pump frame by frame and check positions on each one. Two shipped bugs ended in the right place and looked wrong on the way.
4. **Fix the cause in one place.** If a fix needs a number tuned to one case, the rule behind it is wrong.
5. **Ask what else takes the path you changed.** List the callers of the function before you finish. Version 0.1.7 fixed the scroll-down button and broke sending, because both call `jumpToBottom`.
6. **Run the whole suite**, not only the new test.

## Tests

- Every change comes with tests. Line coverage of the packages is kept near 100%.
- Where each kind of test goes:
  - store, segments, policies: unit tests in `steady_chat_list_core/test`;
  - controller behaviour without widgets: `controller_test.dart` and `controller_more_test.dart`, with `FakeViewport`;
  - anything that scrolls or is drawn: widget tests with `ListHarness`;
  - the chat list: engine tests in `steady_chat_list_core/test/chat_list` (`FakeChats`, `Recorder`), widget tests in `steady_chat_list/test/chat_list` (`InboxHarness`).
- In a widget test, do not `await` a real future (a stream subscription's `cancel()`, anything after `tester.runAsync`) and then call `pump`: the test stops without failing. Use `unawaited`.
- A test that waits a fixed time can pass by luck. When a change moves a request earlier or later, read a failing test before you change its expectation: decide whether the test or the code is wrong.
- Never weaken an assertion to make a test pass. If an expectation is out of date, say why in the commit message.
- `tool/check.sh` runs everything below, with a time limit for every step. Before you finish, from the repo root:

  ```sh
  dart format --set-exit-if-changed .
  flutter analyze
  (cd packages/steady_chat_list_core && dart test)
  (cd packages/steady_chat_list && flutter test)
  (cd packages/steady_chat_list_drift && dart test)
  (cd example && flutter test)
  ```

  All must be clean. Changes to the view or the scroll position also need the stress tests listed in `CONTRIBUTING.md`.

## Behaviour changes

- Behaviour that differs from the obvious goes in [DECISIONS.md](DECISIONS.md) as the next `D` number, with the reason and how it was found. Read the entries near the code you change: many odd-looking lines have one.
- The `§` numbers in comments and tests point to an internal specification that is not in the repo. `DECISIONS.md` is the record you can rely on.
- A change in what users of the package see goes in `CHANGELOG.md` and in `packages/steady_chat_list/CHANGELOG.md`. Mark fixes with **Fixed:** and say what the user saw, not what the code did.
- If a rule in `AI_GUIDE.md` or a dartdoc comment disagrees with the code, one of them is a bug. Fix it in the same change. A wrong sentence in the guide once stalled paging in the app that followed it.
- `packages/steady_chat_list/README.md` is a copy of the guide part of the root `README.md`. Change both together.

## Releases

- All packages share one version. Bump the three `pubspec.yaml` files and the `steady_chat_list_core: ^x.y.z` constraints together, and add a changelog section to every package, also when it has no changes.
- Work on `develop`: commit and push there. `main` only moves forward to a release commit.
- **Publish only when the owner says so.** A go-ahead covers one version, not the next one.
- Order: merge `develop` into `main` (fast-forward) and push, publish `steady_chat_list_core`, wait until pub.dev lists it, then publish `steady_chat_list`. `publish.sh` does the two publishes. `steady_chat_list_drift` is not published.
- The dry run of `steady_chat_list` prints one hint about `pubspec_overrides.yaml`. That hint is expected. Any warning is not.
- A fix for a regression is a new version. Never republish or retract quietly, and name the version that introduced the problem in the changelog.

## Checking against a real app

- The package's own tests and the example did not catch the bugs fixed in 0.1.3 to 0.1.8. A real app with real data did.
- Before a release that changes scrolling, opening or paging, run it in an app through a local path override (`dependency_overrides` with `path:`), and remove the override after publishing.
- A hot restart does not pick up a changed dependency source. The app has to be stopped and started again.
- State what you verified and where. "Tests pass" and "seen working in the browser" are different claims, so do not merge them into one.

## Known weak spots

- **Overlays on the list.** The package cannot be told that part of the viewport is covered by a header. Apps work around it with fixed insets. A `coveredTop` setting is the planned fix.
- **Read state.** The package expects the server to send where reading stopped. An app that only has an unread count has to set and clear `ReadState` by hand, and stale state draws the divider in the wrong place.
- **Estimated extents.** Until the last row of a window is laid out, the end of the content is an estimate. Do not aim a scroll at `maxScrollExtent` unless that row is built (D123).
- **The chat list is new.** It has been run by its tests, its benchmarks, the example in Chrome and one real app on web (five sections, the archive and a chat picker), not on Android or iOS. It does not restore its scroll position, and a jump to a row thousands of rows away is one long frame (L6).
- **Platforms.** Most verification so far was on web. Say so when a change has not been run on Android or iOS.
