# Phase 8: Images

Goal: a picture sits in a note exactly where it was put, and works with no connection.

Decisions 5 and 18 in `decisions.md` apply. `image_picker` may be added; the `image` package
may move from the dev dependencies to the main ones if the phase needs it.

## 8.1 Where the pictures live

- An image is a block of kind `image`; its `text` is the caption.
- `note_files`: `id`, `account_id`, `note_id`, `block_id`, `path` (in cloud storage), `mime`,
  `width`, `height`, `bytes`, `uploaded_at`, and the usual stamps. Local version up by one;
  one migration; synced.
- Cloud: a private storage bucket `notes`, with paths `<account_id>/<note_id>/<file id>`. Its
  rules read the notebook from the first part of the path: members read, editors and owners
  write. The migration makes the bucket and the rules.
- On the device: the picture and a small copy for cards are kept so they show offline, on
  Android and in the browser. They are not in the synced tables.

## 8.2 Putting one in

- From the camera, from the gallery (several at once), by paste, and by dropping files on the
  note on desktop.
- It goes in at the cursor, as a block between lines, and can be dragged like any block.
  Keep puts every picture at the top; here it stays where it is put (decision 18).
- Before it is stored it is made smaller: the longest side at most 2,048 px, as a JPEG, or
  kept as PNG when it has transparency. Turned the right way up, with its place data and
  other hidden data removed.
- A picture over 20 MB before shrinking, or a file that is not a picture, is refused with a
  plain message.

## 8.3 Offline and upload

- A picture shows at once from the device. Its upload waits in a queue that survives a
  restart, retries with growing waits, and never blocks typing.
- Another device shows a placeholder of the right shape until the picture has arrived, then
  keeps it for offline use.
- The queue is a plain state machine, tested apart from the network.

## 8.4 Looking

- In the note: the full width of the text on a phone, at most a comfortable width on
  desktop, with its caption under it.
- A tap opens a viewer: pinch and double tap to zoom, swipe to the note's other pictures,
  Save and Send.
- On the card: the note's first picture as a cover, cropped; a count when there are more.
- Search gets its "has an image" filter, and captions are searched.

## 8.5 Removing

- Removing an image block removes it from the note at once. Its file leaves cloud storage
  when the note is gone for good, or 30 days after the block was removed, by a sweep the app
  runs for editors when it starts.
- Settings shows how much room each notebook's pictures take.

## 8.6 With the rest

- Backup and restore do not carry pictures; the Backup page says so and points to Export
  (Phase 12).
- Privacy policy: pictures added to notes are stored on the device and, once signed in, in
  the cloud. Help: a topic. Pictures of the screens: a note with images between lines, the
  viewer, a card with a cover, an upload waiting, phone and desktop, light and dark.

## Acceptance criteria

- [ ] A picture put between the second and third lines is there, in that place, after a
      restart and on a second device.
- [ ] With no connection a picture can be added and seen; it uploads by itself later, also
      after the app was closed in between.
- [ ] A 12 megapixel photo is stored with its longest side at 2,048 px, upright, and with no
      place data.
- [ ] A member of another notebook cannot read the file, by the storage rules.
- [ ] A viewer sees the pictures and cannot add or remove one.
- [ ] Deleting a note forever removes its files from the cloud.
- [ ] Tests cover the upload queue, the storage paths, the sweep, and the database upgrade;
      the storage rules are tried as `rules.md`, "Trying a migration", says, as far as the
      stub allows, and the rest is listed as open.
- [ ] Notes from earlier phases read exactly as before (rule 1).
