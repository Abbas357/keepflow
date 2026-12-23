# The Play listing

Copy each part into Play Console, Grow users, Store presence, Main store listing. The number is
the most characters Play takes.

## App name (30)

```
KeepFlow: Notes and Lists
```

## Short description (80)

```
Notes, lists and reminders in categories you nest. Works offline. No ads.
```

## Full description (4000)

```
KeepFlow keeps your notes and lists in order. Your home screen is a page of category tiles, like the apps on a phone. Open one, and inside are its notes and more categories, as deep as you want: Work, then Meetings, then Weekly.

It works without an account and without a connection. Open it, write, and it is saved as you type.

WRITE
• Notes and tick lists in one: any line can have a box
• Lists inside lists, up to three levels, with ticked items left in place, moved to the bottom or hidden
• Bold, italic, headings, bullets, numbered lines and links
• Pictures, videos and files between the lines of a note, up to 50 MB each
• Links from one note to another, and templates for what you write again and again

FIND
• Categories with their own icon and colour, nested as deep as you like
• Order notes by hand, date or title, for each category
• Search every word, offline, in one category or everywhere
• Pin, colour, move, copy or archive many notes at once, with Undo

REMEMBER
• Reminders for a note or for one item of a list, once or repeating
• They ring with the app closed and without a connection

NEVER LOSE A NOTE
• Undo while you write, and a history of what each note said before
• A trash that keeps deleted notes for 30 days
• Backup to a file, and export to Markdown, plain text or PDF
• Bring in notes from Markdown, text files and other notes apps

TOGETHER
• Sign in with Google to have the same notes on your phone and on the web
• Share a category by Gmail address or QR code: can edit, or view only
• See who changed what. Two people can change different lines at the same time

YOURS
• No ads, and your notes are not sold or used for advertising
• A lock for the app, and private notes that show only their title until you pass it. The lock guards the screen and is not encryption
• Light and dark, and the text size your phone is set to

Signing in is optional. Without it your notes stay on your device.
```

## What's new, version 1.0.0 (500)

```
The first version of KeepFlow. Notes and tick lists in categories you nest as deep as you like, pictures and files, reminders, search, history, a lock, sharing, import and export. It works offline.
```

## The rest of the form

| Field | Answer |
| --- | --- |
| App or game | App |
| Category | Productivity |
| Free or paid | Free (it cannot become paid later) |
| Contact email | Your choice; it is shown to everyone. The policy names two addresses |
| Privacy policy | https://abbas357.github.io/keepflow/privacy/ |
| App icon | `assets/brand/app_icon_square.png` (512 by 512) |
| Feature graphic | `pictures/feature.png` (1024 by 500) |
| Phone screenshots | `pictures/phone-1.png` to `phone-6.png` (1080 by 1920) |
| 7 and 10 inch tablet screenshots | `pictures/tablet-1.png` to `tablet-3.png` (1920 by 1080), the same for both |

The pictures are made again, after a change to the look, with:

```
flutter test test/screenshots_test.dart --plain-name store --dart-define=STORE=docs/store/pictures --dart-define=FONTS=<flutter folder>/bin/cache/artifacts/material_fonts
```
