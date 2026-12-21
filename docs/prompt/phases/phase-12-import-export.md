# Phase 12: Import and export

Goal: years of Google Keep notes come in with one file, and everything can leave again in a
form any program reads.

Decisions 5 and 21 in `decisions.md` apply. `archive`, `pdf` and `printing` may be added.
This is one of the two places where Google Keep is named (`rules.md`, "Product").

No table changes are expected.

## 12.1 Import from Google Keep

- The person downloads their Keep data from Google Takeout and picks the zip. The help page
  shows the steps.
- Each note in it becomes a note: title, text, checklist items with their ticks, labels,
  colour (the nearest of the app's ten), pinned, archived, and the dates it was made and last
  edited (`created_at` and `edited_at`, so imported notes sort where they belong).
- Pictures attached to a note come in as image blocks at the top, as Keep showed them. Web
  links in the text stay links. Drawings come in as pictures. Voice recordings are skipped
  and counted.
- Notes in Keep's trash are skipped unless "also bring the trash" is ticked.
- First a preview: how many notes, lists, labels and pictures, what will be skipped and why,
  and which notebook they go to. Then the import runs with a progress bar, can be left
  running, and never blocks the app.
- Picking the same file again adds nothing twice: each imported note's id is made from what
  identifies it in the file.
- The reader is a plain function over the file's contents, tested with made up Takeout files
  in `test/`. No real person's notes are ever put in the repository.

## 12.2 Other things that come in

- Markdown and plain text files, one note each, the title from the first heading or the file
  name.
- A KeepFlow export (12.3), which comes back exactly: this is how notes move between two
  accounts.
- The Markdown reader is a plain function: headings, bold, italic, strikethrough, links,
  bullets, numbered lines, task lines (`- [ ]`), pictures. What it does not know stays as
  text, never dropped.

## 12.3 Export

- One note: as Markdown, as plain text, as PDF, or printed. Phase 4's writers are used. The
  PDF and the print keep the formatting, the ticks and the pictures, and read right to left
  where the text does.
- A selection, a notebook, or everything: a zip with one Markdown file per note in a folder
  per notebook, the pictures in a folder beside them, and each file starting with the note's
  facts (title, labels, colour, pinned, archived, made, edited). File names are safe on
  every system and never clash.
- The zip also holds one `keepflow.json` with everything exactly, for 12.2.
- Private notes (Phase 11, if Done) ask for the check first.
- An export of 5,000 notes with pictures does not freeze the app.

## 12.4 With the rest

- The Backup page explains the difference in two lines: a backup restores this app as it
  was; an export is for reading the notes anywhere.
- Help: a topic for import and one for export. Privacy policy: an imported file is read on
  the device and is not uploaded as a file.
- Pictures: the preview, the progress, the export choices, a PDF of a note, phone and
  desktop, light and dark.

## Acceptance criteria

- [ ] A made up Takeout file with a text note, a list with ticked items, a note with two
      labels, a pinned yellow note, an archived note, a trashed note and a note with a
      picture comes in as the preview said, each as it was.
- [ ] Imported notes carry their own dates and sort by them.
- [ ] The same file picked twice adds nothing the second time.
- [ ] A note with every kind of line, exported to Markdown and read back, is the same note.
- [ ] Everything exported and read into an empty app gives the same notebooks, notes,
      labels and pictures.
- [ ] Two notes with the same title, and a note titled `a/b:c?`, export to files that open
      on Windows, macOS, Linux and Android.
- [ ] A note in Urdu prints and exports to PDF correctly.
- [ ] Tests cover the Takeout reader, importing twice, the Markdown reader and writer both
      ways, and the file names.
- [ ] Notes from earlier phases read exactly as before (rule 1).
