# Phase 11: Lock

Goal: someone who picks up the phone, or looks over a shoulder, does not read the notes.

Decisions 5 and 20 in `decisions.md` apply. `local_auth` may be added.

This guards the screen. It is not end to end encryption: the notes are stored as before, on
the device and in the cloud. The help page and the Lock settings say so in plain words.

## 11.1 App lock

- Settings, Lock: off, or on with "ask again after" (at once, 1, 5 or 15 minutes away from
  the app).
- On Android and iOS the check is the phone's own: fingerprint, face, or the screen lock.
- On the web and on desktop, where there is no such check, a PIN of the app's own, of 4 to 8
  digits, kept on the device as a salted hash and never synced. Five wrong tries wait 30
  seconds, then longer.
- Forgotten PIN: "Erase this device and sign in again" for someone who is signed in (the
  notes come back by sync). Someone who is not signed in is told, when they set the PIN,
  that there is no way back without a backup.
- While locked, nothing of a note is on screen, and the app switcher shows a blank card (on
  Android the window is marked secure while the lock is on).
- A reminder that rings while locked shows "A reminder" with no title.

## 11.2 Private notes

- `notes.private` (0 or 1), a new column: local version up by one, one migration that only
  adds it.
- "Make private" in a note's menu. A private note's card shows its title and a lock, never
  its text, its pictures or its files. It opens after the same check as the app lock, which
  the person is asked to set up if they have not.
- Once opened, private notes stay open until the app is left for the "ask again" time.
- Search finds a private note by its title only, unless private notes are open at that
  moment. Its notices show "A private note". History, Send and Export ask for the check
  first.
- In a shared category, private is a property of the note for every member; each passes the
  check on their own device.
- The Backup page warns that a backup file holds private notes in plain text.

## 11.3 With the rest

- Help: a topic, with the plain words above. Privacy policy: the PIN never leaves the
  device.
- Pictures: the lock screen, the PIN pad, a private card, the settings, phone and desktop,
  light and dark.

## Acceptance criteria

- [ ] With the lock on and "at once", coming back to the app asks for the check before any
      note shows.
- [ ] On the web a wrong PIN is refused, the right one opens, and five wrong tries make the
      person wait.
- [ ] A private note's card shows no text; a word that is only in its body is not found
      while private notes are closed, and is found once they are open.
- [ ] A reminder on a private note rings as "A private note".
- [ ] The PIN is nowhere in the synced tables, a backup file or a log.
- [ ] The help page says plainly that this is not encryption.
- [ ] Tests cover the "ask again" timing, the PIN check and its waits, what search shows for
      private notes, and the database upgrade.
- [ ] Notes from earlier phases read exactly as before (rule 1).
