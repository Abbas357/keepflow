# Releasing KeepFlow

What only you can do, in order. Everything the agent could prepare is in the repository
already. The web app is published by every push to `main` (step 5); Google Play is step 7, and
each of the two can be done without the other.

Version 1.0.0, build 1.

| Step | Needed for the web app | Needed for Android |
| --- | --- | --- |
| 1 Supabase, for sync and sharing | Only for sign-in | Only for sign-in |
| 2 Checks on the live project | Only for sign-in | Only for sign-in |
| 3 Try it | Yes | Yes |
| 4 The release key | No | Yes |
| 5 Publish the web app | Yes | Yes: its privacy and delete-account pages are asked for by Play |
| 6 Firebase, for pushes | No | Optional |
| 7 Google Play | No | Yes |

Without step 1 the app works fully on the device, Sign in is hidden, and nothing is sent
anywhere. It can be published that way first.

## 1. The Supabase project

Follow `docs/SUPABASE_SYNC.md`, "Setting up the project", steps 1 to 8: a project of
KeepFlow's own, the nine migrations in order, a Google sign-in client of KeepFlow's own, the
return addresses, and the address and key given to the builds:

- for the web app, as the repository variables `SUPABASE_URL` and `SUPABASE_KEY`
  (Settings, Secrets and variables, Actions, Variables);
- for Android, as the `defaultValue`s in `lib/core/config/cloud_config.dart`.

Never use Cash Flow's project or its Google client.

## 2. The project's settings for a live app

In the Supabase dashboard:

- **Return addresses.** Authentication, URL Configuration: the Site URL is
  `https://abbas357.github.io/keepflow/`, and the redirect list has the addresses named in
  `docs/SUPABASE_SYNC.md`, step 5. For a live app remove the two `localhost` and
  `127.0.0.1` ones, unless you still try builds on your computer.
- **Ways to sign in.** Authentication, Sign In / Providers: Google on; Email, Phone and
  Anonymous off. KeepFlow only uses Google.
- **Email limits.** KeepFlow sends no email: people sign in with Google, and an invitation
  waits in the app until the person signs in. Supabase's low limit on emails does not matter.
- **Google's consent screen.** Google Cloud Console, APIs and Services, OAuth consent screen:
  Publish app, or only your test users can sign in. Add the home page, the privacy policy
  (`https://abbas357.github.io/keepflow/privacy/`) and the authorised domains
  (`supabase.co`, `github.io`). It asks only for name, email and profile picture, which
  Google does not review; showing the app's own logo there does need a review.
- **Advisors.** Advisors, Security: read what it lists, and ask the agent about anything red.
- **Backups.** The free plan keeps none, and pauses a project nobody has used for a week. For
  other people's notes either take the Pro plan (daily backups), or make one yourself every
  week and keep it off your computer too:

  ```
  supabase db dump --db-url "<connection string>" -f keepflow-schema.sql
  supabase db dump --db-url "<connection string>" --data-only --use-copy -f keepflow-data.sql
  ```

  No plan's database backup holds the pictures and files: they are in Storage, bucket `notes`.
- **Room.** Reports, Usage: the free plan has 500 MB for the database and 1 GB for files, and
  takes files up to 50 MB, which is also KeepFlow's limit.

Then try, with two Google accounts and two devices: sign in, a note on one shows on the
other, share a category as Can edit and as View only, change the same note on both while one
is offline, and delete one of the accounts.

## 3. Try the app

On your computer, for the web app:

```
git pull
flutter build web --release --no-web-resources-cdn
python tool/serve_web.py
```

and open http://127.0.0.1:8080. For Android, without the release key yet:
`dart tool/build.dart dev` makes "KeepFlow Dev", which sits beside the released app with its
own data.

What could not be tried without a phone, so look at it on one:

- a reminder that rings with the app closed, and after a restart of the phone;
- the lock with a fingerprint, and what the list of recent apps shows while it is locked;
- sharing words, a link and pictures into KeepFlow from another app;
- the camera for a picture, a video, and an invitation's QR code;
- Sign in with Google, and coming back to the app after it;
- printing a note, and saving a zip of an export;
- the text size of the phone at its largest, and its screen reader (TalkBack).

## 4. The release key

Google Play and every phone know KeepFlow by this key. Make one for KeepFlow alone; never use
Cash Flow's.

1. On your computer, outside the project's folder:

   ```
   keytool -genkeypair -v -keystore keepflow-release.jks -alias keepflow -keyalg RSA -keysize 4096 -validity 10000
   ```

2. Make `android/key.properties` (git ignores it):

   ```
   storeFile=C:/keys/keepflow-release.jks
   storePassword=<the password>
   keyAlias=keepflow
   keyPassword=<the password>
   ```

   Use forward slashes in the path, on Windows too.
3. **Back up both files, and the password, in two places** that are not this computer, such as
   a password manager and a USB stick. An app installed from your own APK can only be updated
   with the same key.
4. Build and try it on a phone:

   ```
   dart tool/build.dart
   ```

   Send `KeepFlow-v1.0.0-arm64-v8a.apk` to the phone and open it. "KeepFlow Dev" can stay.

## 5. Publish the web app

1. In the repository on GitHub: Settings, Pages, Source: **GitHub Actions**.
2. **Every push to `main` is published** (on since 2026-12-23, when you approved it). To publish
   again without a push, for example after changing a repository variable, use Actions, "Web app on
   GitHub Pages", Run workflow. To stop publishing by push, take `push: branches: [main]` out of
   `.github/workflows/pages.yml`.
3. When the run is green, open https://abbas357.github.io/keepflow/, and also
   https://abbas357.github.io/keepflow/privacy/ and
   https://abbas357.github.io/keepflow/delete-account/.

## 6. Firebase, for pushes (optional)

Without it, a phone hears of other people's changes when the app is opened. Reminders do not
need it. To turn it on: `docs/SUPABASE_SYNC.md`, "Turning on Firebase push". Keep
`google-services.json` with the backup of the release key, and build again after adding it.

## 7. Google Play

1. **A developer account** at https://play.google.com/console, paid once. If it is a personal
   account made after 13 November 2023, Google asks for a closed test with at least 12 people
   for 14 days in a row before the app can go to everyone. Start that early.
2. **Create app.** Name, language, app, free.
3. **The key.** Setup, App signing. Google signs what Play installs. If phones should be able
   to move between your own APK and the one from Play, choose to give Google your key from
   step 4 (Use an existing key). Otherwise Google makes its own, and someone who has your APK
   must remove it first, which erases what was not synced or backed up. With the same key a phone
   goes from your APK to Play's app, but not back: `play` gives the bundle a higher build
   number than the APKs on purpose.
4. **The listing.** Copy it from `docs/store/listing.md`, with the pictures in
   `docs/store/pictures/`.
5. **App content.** Answers are in `docs/store/data-safety.md`.
6. **The bundle.** Play takes a bundle, not the APKs:

   ```
   dart tool/build.dart play
   ```

   Upload `KeepFlow-v1.0.0.aab` to Testing, Internal testing first, install it from there on
   your phone, then go on to the closed test and to Production. "What's new" is in
   `docs/store/listing.md`.

One thing to weigh before the listing goes up: the name begins with "Keep", and so does
Google's own notes app. The app, its look and its texts are KeepFlow's own, but a trademark
complaint is possible, and a name is hard to change later.

## The next versions

1. Raise `version` in `pubspec.yaml` (the number after the `+` must go up each time) and
   `appVersion` in `lib/core/config/brand.dart` with it.
2. If there is a new file in `supabase/migrations/`, run it in Supabase **before** the new app
   is out.
3. Push `main` for the web; `dart tool/build.dart play` for Google Play.
