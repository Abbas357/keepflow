# Phase 14: Release

Goal: KeepFlow 1.0.0 is ready for other people: checked from end to end, and published when
the user says so.

Decision 4 in `decisions.md` applies. This phase adds no feature. It is built last.

Nothing here is published by the agent. The agent prepares; the user publishes.

## 14.1 Close what is open

- Read the Open column of every phase in `Prompt.md` and every "Open" in `CHANGELOG.md`. Fix
  what can be fixed here; list the rest for the user with what each needs.
- Run the acceptance list of every phase again against the present build. Report any that
  no longer holds, and fix it.

## 14.2 The whole app, looked at

- A first run: the welcome, Home with its one tile "My notes" and one line of help, Sign in,
  the first category, the first note. No sample notes or categories are put in.
- Every screen at phone and desktop width, light and dark, as an owner, an editor and a
  viewer.
- With the system's text size at 200 percent nothing is cut off or overlaps.
- Every control has a name for screen readers; the colours meet the usual contrast for
  text; the desktop app can be used with the keyboard alone.
- The whole app in a right to left language: notes in Urdu from Phase 2 on, and the layout
  where the device's language is right to left.

## 14.3 Speed and size

- With 5,000 notes in 200 categories, some of them six levels deep: the time to the first
  screen, to a category's first page, to a new note with the keyboard up, and to search
  results. Record them in `CHANGELOG.md`.
- The first download of the web app (`main.dart.js` and what loads before the first screen),
  with `tool/measure_start.mjs`. Anything a first screen does not need is in a later part.

## 14.4 Words

- Help covers every feature that exists, and names none that does not.
- The privacy policy is final and its web page is generated from it. The delete my account
  page works.
- `docs/store/`: the Play listing's short and full description, the first "What's new", and
  the answers for the data safety form, taken from the privacy policy. The listing says what
  KeepFlow is in its own words and does not use Google Keep's name.
- Store pictures made by `test/screenshots_test.dart` at the sizes Play asks for.
- `README.md` final.

## 14.5 Ready to publish

- Version `1.0.0+1` in `pubspec.yaml`.
- The Pages workflow gets its `push: branches: [main]` trigger back, in a commit of its own
  that is the last of this phase, pushed only after the user says "publish" in the
  conversation. Until then it stays by hand.
- `docs/RELEASE.md`: what only the user can do, step by step:
  - a release keystore and `android/key.properties` of KeepFlow's own, with a backup;
  - `dart tool/build.dart` on their computer, and trying the APK on a phone;
  - Firebase for pushes (`google-services.json`), optional;
  - the Supabase project's settings checked for a live app (redirect addresses, email
    limits, backups);
  - the Play Console listing, with the texts and pictures from `docs/store/`;
  - turning on GitHub Pages (Settings, Pages, Source: GitHub Actions).

## Acceptance criteria

- [ ] Every earlier phase's acceptance list holds on the present build, or what does not is
      fixed or listed.
- [ ] A first run reaches a first note in under ten seconds of the person's time, signed out.
- [ ] No screen is cut off at 200 percent text size, in either theme, at either width.
- [ ] The four speeds and the first download size are recorded.
- [ ] Help, the privacy policy and the store texts match what the app does.
- [ ] `flutter analyze` is clean, `flutter test` passes, and the release web build succeeds
      with `--base-href /keepflow/`.
- [ ] Nothing was published without the user saying so, and `docs/RELEASE.md` lists what is
      theirs to do.
