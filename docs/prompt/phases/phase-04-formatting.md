# Phase 4: Formatting

Goal: bold, headings, bullets and links that look the same on the phone and on the web, with
nothing to learn.

Decision 7 in `decisions.md` applies. No package is added: the editor is the project's own.
No table changes: a block's `marks` and `kind` columns exist since Phase 2.

## 4.1 Inside a line

- Bold, italic, underline, strikethrough and link, over a selection or switched on before
  typing. What shows is the styled text, with no marks to see.
- Stored beside the text, in the block's `marks`: a list of ranges, each with its start, its
  end and its kind, and for a link its address. The block's `text` stays plain, so search and
  export read it as it is.
- The logic is apart from the screens (a `MarkedText`): typing inside a range extends it;
  typing at its end extends it only while the style is still switched on; deleting shrinks or
  removes it; Enter splits the ranges with the block and Backspace joins them; ranges of one
  kind that touch become one. Offsets count what the person sees as one letter, in any script
  (rule 6).

## 4.2 Whole lines

- Kinds `h1`, `h2`, `bullet` and `number`, beside `text` and `check`. Bullets and numbered
  lines indent like checklist items (Phase 3) and number themselves by run and depth.
- Typing at the start of a line: `# ` and `## ` for headings, `- ` or `* ` for a bullet,
  `1. ` for a numbered line. Undo right after puts the typed marks back as text.

## 4.3 The toolbar and the keys

- A toolbar: above the keyboard on a phone, at the top of the note on desktop. Each button
  shows whether it is on for the selection.
- Ctrl+B, Ctrl+I, Ctrl+U, Ctrl+Shift+X (strike), Ctrl+K (link), Ctrl+Alt+1 and 2 (headings),
  Ctrl+Shift+8 (bullets), Ctrl+Shift+7 (numbered). Cmd on a Mac.

## 4.4 Links

- An address typed or pasted (http, https, www, an email) is a link at once, with nothing
  stored. A link put on words keeps its address in `marks`.
- A tap opens it on a phone; on desktop Ctrl+click opens and a plain click places the
  cursor. Hovering or a long press shows the address, with Open, Copy and Remove.

## 4.5 Copy, paste, cards

- Pasting from outside brings plain text. Copying inside KeepFlow and pasting inside it keeps
  the formatting and the line kinds.
- "Copy as Markdown" and "Copy as plain text" for a note. The two writers (a note to Markdown,
  a note to plain text) are plain functions that Phases 10 and 12 reuse.
- Cards show the formatting in small: headings a little heavier, bold as bold, bullets as
  bullets.

## Acceptance criteria

- [x] Bold put on a word is still on exactly that word after typing before it, after it and
      in the middle of it, and after a restart and a sync to a second device.
- [x] Enter in the middle of a bold phrase gives two blocks, each bold where it was.
- [x] `## ` at the start of a line makes a heading and removes the typed marks; Undo brings
      them back as text.
- [x] Numbered lines count 1, 2, 3, start again after a line of text, and count on their own
      at each depth.
- [x] A pasted web address opens the browser when tapped.
- [x] The same note looks the same on a phone and on the web.
- [x] Bold on part of an Urdu word, and on a word with an emoji, stays on the right letters.
- [x] "Copy as Markdown" of a note with every kind gives correct Markdown.
- [x] Tests cover every `MarkedText` operation, numbering, the typed shortcuts and both
      writers.
- [x] Notes and lists from Phases 2 and 3 read exactly as before (rule 1).
