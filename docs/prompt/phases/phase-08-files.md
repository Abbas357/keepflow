# Phase 8: Images, video and files

Goal: a picture, a video or any file sits in a note exactly where it was put, and works with
no connection.

Decisions 5, 6 and 18 in `decisions.md` apply. `image_picker`, `video_player` and
`open_filex` may be added; `file_picker` is in the shell; the `image` package may move from
the dev dependencies to the main ones if the phase needs it.

## 8.1 Where they live

- A picture, a video or a file is a block of kind `image`, `video` or `file`; its `text` is
  the caption.
- `note_files`: `id`, `account_id`, `note_id`, `block_id`, `kind`, `name` (the file's own
  name), `path` (in cloud storage), `mime`, `bytes`, `width`, `height`, `duration_ms` (the
  last three empty where they do not apply), `uploaded_at`, and the usual stamps. Local
  version up by one; one migration; synced.
- Stored as binary (decision 18): never as a data URL, and never inside a table row or the
  outbox. `note_files` holds the facts about a file, not its bytes.
- Cloud: a private storage bucket `notes`, with paths `<account_id>/<note_id>/<file id>`. Its
  rules read the top category from the first part of the path: members read, editors and
  owners write. The migration makes the bucket, its rules and its limit of 50 MB a file.
- On the device each one is kept as a file of its own, so it shows offline: in the app's own
  folder on Android and desktop, and in the browser's storage on the web, where the app asks
  the browser to keep that storage for good when the first file is added. A small copy of
  each picture is kept for cards. None of this is in the synced tables. `CHANGELOG.md` says
  which browser storage was used.

## 8.2 Putting one in

- A picture: from the camera, from the gallery (several at once), by paste, and by dropping
  it on the note on desktop.
- A video: from the camera, from the gallery, or as a file.
- A file of any type (a document, a spreadsheet, a PDF, a zip, a sound): from the device's
  file picker, or dropped on the note on desktop.
- It goes in at the cursor, as a block between lines, and can be dragged like any block.
  Keep puts every picture at the top; here it stays where it is put (decision 6).
- A picture is made smaller before it is stored: the longest side at most 2,048 px, as a
  JPEG, or kept as PNG when it has transparency. Turned the right way up, with its place
  data and other hidden data removed.
- A video or a file is stored exactly as it is. Nothing changes its bytes.
- One file is at most 50 MB (decision 18): a picture before it is made smaller, a video and
  a file as they are. A bigger one is refused with a plain message that names the limit,
  and nothing of it is left behind. The limit is one number in the app, the same as the
  bucket's.

## 8.3 Offline and upload

- It shows at once from the device. Its upload waits in a queue that survives a restart,
  retries with growing waits, runs one file at a time, and never blocks typing. A big upload
  shows how far it is on its block.
- Another device shows a placeholder of the right shape until it has arrived. Pictures, and
  files up to 5 MB, are fetched by themselves and kept for offline use. A bigger video or
  file is fetched when it is first opened, or by "Keep on this device", and then kept.
- The queue is a plain state machine, tested apart from the network.

## 8.4 Looking

- A picture in the note: the full width of the text on a phone, at most a comfortable width
  on desktop, with its caption under it. A tap opens a viewer: pinch and double tap to zoom,
  swipe to the note's other pictures and videos, Save and Send.
- A video in the note: a tile with a play mark, its name, its length and its size. A tap
  plays it in the viewer, with play and pause, a bar to move along it, sound, and full
  screen. No still picture is made from a video in this round.
- A file in the note: a row with an icon for its type (document, sheet, slides, PDF, zip,
  sound, other), its name and its size. A tap opens it in the device's own app for that
  type on Android and desktop, and downloads it on the web. "Save a copy" and Send are in
  its menu. KeepFlow does not show or edit documents itself.
- On the card: the note's first picture as a cover, cropped, with a count when there are
  more, and a paperclip with the count of its videos and files.
- Search gets its "has a file" filter (any, or pictures, video or files alone), and captions
  and file names are searched.

## 8.5 Removing

- Removing the block removes it from the note at once. Its file leaves cloud storage when
  the note is gone for good, or 30 days after the block was removed, by a sweep the app runs
  for editors when it starts.
- Settings shows how much room each top category's files take, on this device and in the
  cloud, with the biggest files listed so room can be made. "Remove from this device" frees
  a file that is safely in the cloud; it is fetched again when opened.

## 8.6 With the rest

- Backup and restore do not carry pictures, video or files; the Backup page says so and
  points to Export (Phase 12).
- `docs/SUPABASE_SYNC.md`: the bucket, where its 50 MB limit is set, and how much storage
  the free plan gives.
- Privacy policy: pictures, video and files added to notes are stored on the device and,
  once signed in, in the cloud. Help: a topic. Pictures of the screens: a note with a
  picture, a video and a file between lines, the viewer, a card with a cover and a
  paperclip, an upload waiting, the room used in Settings, phone and desktop, light and
  dark.

## Acceptance criteria

- [x] A picture put between the second and third lines is there, in that place, after a
      restart and on a second device.
- [x] A 30 MB video and a 2 MB `.xlsx` added to a note are there, in place, after a restart
      and on a second device, and each is byte for byte what was put in (a checksum agrees).
- [x] With no connection a picture, a video and a file can be added and opened; they upload
      by themselves later, also after the app was closed in between.
- [x] A 12 megapixel photo is stored with its longest side at 2,048 px, upright, and with no
      place data.
- [x] A file of 51 MB is refused with a message that names the limit, and nothing of it is
      left on the device or in the queue.
- [x] No file's bytes are in a table row or in the outbox.
- [ ] A video plays on Android and on the web. An `.xlsx` opens in the phone's own app and
      downloads on the web (a real phone is the user's to try). *(Both tried on the web; on
      Android neither, for want of a phone and an Android SDK.)*
- [x] A member of another top category cannot read the file, by the storage rules.
- [x] A viewer sees and opens them and cannot add or remove one.
- [x] Deleting a note forever removes its files from the cloud.
- [x] Tests cover the upload queue, the storage paths, the size limit, what is fetched by
      itself and what waits, the sweep, and the database upgrade; the storage rules are
      tried as `rules.md`, "Trying a migration", says, as far as the stub allows, and the
      rest is listed as open.
- [x] Notes from earlier phases read exactly as before (rule 1).
