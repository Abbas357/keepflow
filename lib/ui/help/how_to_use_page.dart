import 'package:flutter/material.dart';

import '../widgets/common.dart';
import 'keep_steps.dart';

class HelpTopic {
  final IconData icon;
  final String title;
  final List<String> steps;

  const HelpTopic(this.icon, this.title, this.steps);
}

const helpTopics = [
  HelpTopic(Icons.grid_view_rounded, 'Categories', [
    'Home shows your categories as tiles, like the apps on a phone. A new person starts with one, "My notes".',
    'The plus at the top adds a category. Give it a name, an icon and a colour.',
    'Open a category to see what is in it. The plus inside adds a sub-category, and sub-categories can hold their own, as deep as you like.',
    'The path at the top shows where you are. Tap a part of it, the back arrow, or Esc to go up.',
    'Two categories in the same place cannot share a name; in different places they can.',
  ]),
  HelpTopic(Icons.sticky_note_2_outlined, 'Notes', [
    'Open a category and choose New note on a phone, or Take a note on a computer. Ctrl+N starts one from anywhere (Alt+N in a browser). New list, beside it, starts a note whose first line is an item to tick (Ctrl+L, or Alt+L in a browser).',
    'Type a title and the note. Enter starts a new line. There is no Save button: the note is saved by itself as you type and when you leave it.',
    'The top of an open note shows where it lives; tap a part of the path to go there. Esc or the back arrow closes it.',
    'A category shows its own notes under its tiles, pinned ones first. The View button beside the count shows them as a grid or a list, as roomy or compact cards, and with or without the time each was last edited.',
    'Pin, Colour, Move to, Archive and Delete are at the top of an open note, and in the menu of a card: right click it on a computer, or on a phone hold it and choose More for this note. On a computer: Alt+P, Alt+C, Alt+M, Alt+A and Alt+Delete.',
    'Move to puts a note in any other category you may write in, in another top category too. Undo shows for a few seconds. Copy to puts a copy there and leaves the note where it is.',
    'In another top category the note is shared with the people who have that one, and those of the first no longer see it. Your own reminders and its history go with it; reminders for everyone do not, and the app says so first. While its files are still being copied the card says Moving, and it goes on by itself, even after the app was closed.',
    'Send, in a note\'s menu, gives the note as plain text to another app on your phone. In a browser that cannot send, it is copied instead.',
    'Note details, in a note\'s menu (Alt+Enter in an open note), says when it was made and last edited and by whom, where it lives, and how many words, items, pictures and files are in it.',
    'All notes, in the menu, lists every note you can open, from every category. Each card shows where the note lives.',
    'A tile shows how many notes are in it and in everything under it.',
    'A note begun on Home goes to the category you last wrote in. Before the first word, tap the place at its top to choose another.',
    'More than 100 notes are shown 100 to a page, with the pages under the cards.',
    'A line holds up to 10,000 characters and a note up to 2,000 lines. Past that the app says so and keeps what you wrote.',
  ]),
  HelpTopic(Icons.checklist_rounded, 'Lists', [
    'Any line of a note can be an item with a box to tick, and items sit between lines of text. The box button in the toolbar of the note, or Ctrl+Shift+C, turns the line you are in (or the lines you selected) into items and back. Typing [] or [ ] and a space at the start of a line does the same.',
    'Tap the box, or press Ctrl+Enter, to tick an item. You can tick items on the card too, without opening the note; the card shows how many are done, as in 3 of 8.',
    'Enter starts the next item. Enter in an empty item steps it out a level, then turns it into text. Backspace at the start of an item turns it into text. Pasting many lines into an item makes an item of each.',
    'Tab and Shift+Tab, or the buttons in the toolbar, move an item in and out, up to three levels below the top. Ticking an item ticks the ones under it; unticking one unticks the items above it.',
    'Drag an item by its handle, or press Alt+Up and Alt+Down, to move it with the items under it. Removing an item removes them too, with Undo.',
    'The list button in the toolbar chooses where ticked items go: they stay in place, move to the bottom under a Ticked line you can fold, or hide. Unticked, an item goes back where it was.',
    'The same button has Untick all and Delete ticked, each with Undo, and turns every line into an item or every item into text.',
    'Two people can tick the same list at the same time: each tick changes only its own item, so none is lost.',
  ]),
  HelpTopic(Icons.format_bold_rounded, 'Formatting', [
    'The toolbar sits at the top of an open note on a computer, and above the keyboard on a phone. Its buttons show what is on where the cursor is.',
    'Select words and choose Bold, Italic, Underline, Strikethrough or Link. With nothing selected, a style you switch on is for what you type next, until you switch it off.',
    'On a computer: Ctrl+B, Ctrl+I, Ctrl+U, Ctrl+Shift+X for strikethrough and Ctrl+K for a link. On a Mac, Cmd in place of Ctrl.',
    'Whole lines: H1 and H2 make headings (Ctrl+Alt+1, Ctrl+Alt+2), and lines can be bullets (Ctrl+Shift+8) or numbered (Ctrl+Shift+7). Bullets and numbers go in with Tab like items, and numbers count by themselves at each level.',
    'At the start of a line, # and a space makes a heading, ## a smaller one, - or * a bullet, and 1. a numbered line. Ctrl+Z, or Backspace right after, puts back what you typed.',
    'Web addresses, www. addresses and emails are links as soon as you type or paste them. On a phone a tap opens one; on a computer Ctrl+click opens it and a plain click puts the cursor there. Point at a link, or hold it on a phone, to see its address with Open, Copy and Remove.',
    'Copy and paste inside KeepFlow keeps the formatting and the kinds of lines. Words pasted from elsewhere come in plain.',
    'Copy as Markdown and Copy as plain text are in the menu at the top of a note, and in a card\'s menu.',
  ]),
  HelpTopic(Icons.link_rounded, 'Links between notes', [
    'Type [[ in a note and a list of your notes opens, the last edited first. Go on typing to narrow it by title, then tap one, or press Enter. Link to a note, in the menu at the top of a note, types the [[ for you.',
    'The link always shows the title the note has now: rename that note, and every link to it changes.',
    'A tap on the link opens the note. Back, or Esc, returns to the one you came from.',
    'Linked from, at the foot of a note, lists the notes that link to it.',
    'A link is one thing: Backspace after it, or a change inside it, takes it out whole. Point at it, or hold it on a phone, for Open and Remove.',
    'Copied to another app or exported, a link is the title of the note, as plain words.',
    'In a shared category, a link to a note in a category the other person does not have shows them only A note you cannot open, never its title. A link to a deleted note is struck through.',
  ]),
  HelpTopic(Icons.file_copy_outlined, 'Templates and duplicates', [
    'A template is a note kept to make new ones from. Keep as template, in the menu of a note (Alt+T), takes it out of its category\'s list and into Templates, in the main menu.',
    'To start a note from one, hold New note on a phone, or press the small arrow beside Take a note on a computer (Ctrl+Shift+N, or Alt+Shift+N in a browser). The new note goes into the category you are in, with every item unticked. The template stays as it is.',
    'Open a template to change it, or to press New note from this. Make it a note again, in its menu, puts it back in its category.',
    'With no template yet, Add starter templates gives you four: Shopping list, To do, Meeting notes and Packing list. They are yours to change or delete.',
    'A template is shared with the people who have its category. Search leaves templates out unless you choose Templates under the search box.',
    'Duplicate, in the menu of any note (Alt+D), makes another one like it in the same category, ticks and all.',
  ]),
  HelpTopic(Icons.add_to_home_screen_rounded, 'Capture from anywhere', [
    'On Android, choose KeepFlow in the share sheet of any app to save words, a link or pictures. Choose the category, or a note to add them to, and press Save: the app you were in shows again.',
    'A short first line becomes the title of the note.',
    'What you share is saved on this device at once, with no internet too.',
    'Hold the KeepFlow icon on your home screen for New note and New list.',
    'Installed from a browser, KeepFlow has the same two under its icon, and shows in the share sheet of your phone or computer where the browser allows it.',
  ]),
  HelpTopic(Icons.attach_file_rounded, 'Pictures, videos and files', [
    'The paperclip in the toolbar of an open note adds pictures, videos or any other file where the cursor is, between two lines or at the end. On a phone it can also take a picture or record a video. Alt+I picks files on a computer.',
    'In a browser you can also paste a picture into the note, or drag files onto it from your computer.',
    'Drag one by its handle, or use its menu, to move it. The menu also saves a copy, sends it to another app and takes it out of the note, with Undo. Under each you can write a caption, which search finds; a file is found by its name too.',
    'Tap a picture to see it large, zoom with two fingers or a double tap, and swipe to the next. Videos play in the app. Any other file opens in the app your device has for it, or downloads in a browser. What you change there is not saved in the note: add the changed file again.',
    'Each can be up to 50 MB. Pictures are made smaller, to at most 2,048 pixels on the long side, and lose the place they were taken; a moving GIF becomes a still picture. A picture your device cannot read goes in as an unchanged file, and the app says so. Videos and files are kept exactly as they are.',
    'They are on this device at once and work with no internet. Signed in, they upload by themselves: Waiting to upload shows on one that is not in the cloud yet, and it goes on by itself, even after the app was closed.',
    'On your other devices, pictures and small files come by themselves. A video or file over 5 MB comes when you open it.',
    'Settings, Room for files shows what each category takes and the biggest files. Removing one from this device leaves it in the note and in the cloud, and it comes again when you open it.',
    'Someone who can only view a shared category can open and save its files, but not add or remove any.',
  ]),
  HelpTopic(Icons.history_rounded, 'History and undo', [
    'While you write, Ctrl+Z takes back your last step and Ctrl+Y, or Ctrl+Shift+Z, makes it again. On a phone the two arrows at the start of the toolbar do the same. A step is one thing you did: a run of typing, Enter, a join, a move, a tick, a style, a removed line, Delete ticked.',
    'Undo takes back only what you did since you opened the note. What someone else changed meanwhile, or what came from your other device, stays.',
    'After a note is closed, History is the way back. It is in the menu at the top of an open note (Alt+H) and in a card\'s menu.',
    'KeepFlow keeps what a note said before you change it: at your first change after opening it, and then at most every ten minutes while you keep writing. Each entry shows when, and whose change it was kept before.',
    'Open an entry to read it. Show changes marks what the note has lost since then in red, struck through, and what it has got since in green, underlined, down to the words inside a line. Switch it off to read the version plainly.',
    'Copy takes the version as plain text. Put this version back makes the note say it again. What the note said just before is kept as an entry too, so putting back can itself be taken back.',
    'When two devices change the same line with no internet, the later change shows. The words that lost are kept in History, marked Conflict, so nothing either of you wrote is gone.',
    'A picture, a video or a file that was in the note then shows again if it is still kept; one taken out more than 30 days ago is gone, and the version says so.',
    'All versions of the last day are kept, then one a day for a month, then one a week for a year, and never more than 50 for a note. A note deleted forever takes its versions with it.',
    'In a shared category, Activity in the three dots at the top lists who made, changed, moved, archived, deleted or restored which note or category, and when. It shows names and titles only, never what a note says.',
    'Someone who can only view a category can read History and Activity and copy from a version, but cannot put one back.',
  ]),
  HelpTopic(Icons.swap_vert_rounded, 'Order and many at once', [
    'The order button beside the count sorts the notes of a category by hand, last edited, date created or title. Each category keeps its own order on this device, and pinned notes stay on top in every order.',
    'Title order ignores capitals, puts Note 2 before Note 10, and puts notes with no title last, by their first line.',
    'In the order by hand, drag a card between two others (on a phone, hold it first). Move to top and Move to bottom in a card\'s menu reach across the pages. The order by hand is the same on every device.',
    'The coloured dots above the cards keep only the notes of one colour, and the pages count only those. Tap it again, or Show all, for every note.',
    'To choose many, hold a card on a phone, or Ctrl+click it on a computer, then tap the others. Shift+click chooses every card in between. Ctrl+A, or Select all, takes the page, and then offers every note in the category.',
    'Pin, Colour, Move to, Copy to, Archive and Delete at the top then do all of them at once, and one Undo puts every one back. Delete does the same as the bin, and Esc lets the choice go.',
    'With the keyboard alone: Tab goes from card to card, Enter opens one, Shift+F10 opens its menu, Ctrl+Space chooses it, and Ctrl+Shift+Left or Right moves it in the order by hand.',
    'The Archive has its own order: last archived, last edited, date created or title.',
  ]),
  HelpTopic(Icons.notifications_none_rounded, 'Reminders', [
    'The bell at the top of an open note (Alt+R) sets a reminder: later today, tomorrow morning, next week, or any date and time. A note can have several. The sheet lists them, and each can be changed or removed.',
    'An item in a list has a small bell of its own, beside the cross. Its notice names the item, and a tap on the notice opens the note at that line.',
    'Date, time and repeat makes it come back: every day, every weekday, every week on the days you choose, every month, every year, or every few days or weeks, with a last day if you want one. Every month on the 31st rings on the last day of shorter months.',
    'Done ends a reminder, or moves one that repeats to its next time. Snooze brings it back in 10 minutes, in an hour, this evening, tomorrow morning or at a time you pick, and leaves the repeat as it was.',
    'A reminder is your own, even on a note you can only view. In a shared category, those who can edit may set one for everyone: it rings for each person, Done by one is done for all, and a snooze is only yours.',
    'Reminders, in the menu, lists them all: overdue, today, coming up and done. The time also shows on the card and in the note, red when overdue. Nothing rings for a note in the trash.',
    'On Android the phone rings by itself, with the app closed and with no internet. To save battery Android may show a notice a few minutes late. One missed while the phone was off shows when it starts again.',
    'On the web, notices show only while KeepFlow is open in a tab, and only if you allow the browser to show them. What you missed is under Overdue.',
    'Settings has the times that morning, afternoon and evening mean for you.',
  ]),
  HelpTopic(Icons.delete_outline_rounded, 'Archive and trash', [
    'Archive puts a note away: it leaves its category and waits in Archive, in the menu. Unarchive puts it back.',
    'Delete puts a note in Trash, in the menu. Undo shows for a few seconds after an archive or a delete.',
    'A deleted category goes to the trash whole, with its sub-categories and notes. Nothing in it shows anywhere else while it is there.',
    'Everything in the trash shows the days it has left. After 30 days it is gone for good, on every device.',
    'Restore brings a note back to its category, or to the nearest one above it if that one is gone. A category comes back where it was, or in its top category.',
    'Delete forever and Empty trash cannot be undone, so they ask first.',
  ]),
  HelpTopic(Icons.drag_indicator_rounded, 'Arranging tiles', [
    'On a phone, hold a tile and drag it to a new place. On a computer, drag it with the mouse, or go to it with Tab and press Ctrl+Shift+Left or Right.',
    'The order of sub-categories is the same on every device. The order of the tiles on Home is your own, on each device.',
    'The three dots at the top sort the tiles by hand or by name, for Home and for each category on its own. By name, capitals are ignored and Item 2 comes before Item 10.',
    'Move to, in a sub-category\'s menu, puts it with everything in it into any other category you may write in, another top category too. It cannot go inside itself.',
    'In the menu, under Home, the categories show as a tree. Open a level with its arrow, and tap a category to go straight there. The one you are in is marked.',
  ]),
  HelpTopic(Icons.more_horiz_rounded, 'Renaming and deleting', [
    'Hold a tile on a phone, or right click it or use its small button on a computer, for its menu.',
    'Rename and Icon and colour change how it looks. Delete puts it in the trash, with everything in it. Deleting a top category that holds notes asks you to type its name.',
    'Details shows how many sub-categories and notes are in it and under it, when it was made, and who shares it.',
    'Undo shows for a few seconds after a delete and brings all of it back.',
  ]),
  HelpTopic(Icons.search_rounded, 'Search', [
    'The search box at the top finds categories by name, and notes that have every word you type in their title, text or items, in the one you are in and everything under it. Archived notes are found too, and marked.',
    'On Home it looks in every category. Inside one, the button beside the box names the place: press it to look everywhere, and again to come back.',
    'The start of a word is enough, and capitals and accents do not matter. Put "words in quotes" to find them together, and a dash before a word, as in -milk, to leave it out.',
    'The buttons under the box narrow the notes by colour, a list, a picture, video or file, pinned, archived, in the trash, when they were edited and, in a shared category, who wrote them. They work without any words too.',
    'Opening a result marks every match, with arrows to the next and the one before. Your last searches are kept on this device only; remove one, or all of them, from the empty search box.',
    'To find or replace words inside an open note, press Ctrl+F or Ctrl+H, or choose Find in note or Replace from its More menu on a phone. Undo puts back what was replaced.',
    'On a computer, Ctrl+K or / goes to the search box from anywhere (in a line of a note, Ctrl+K adds a link). It also opens pages: type settings and press Enter. Press ? for every keyboard shortcut.',
  ]),
  HelpTopic(Icons.group_outlined, 'Sharing', [
    'A top category is what is shared, with everything in it. Open its menu on Home and choose Share.',
    'Type their Gmail address, or show them a QR code to scan, and choose Can edit or View only.',
    'They sign in with Google, accept the invitation, and then see the category and every sub-category.',
    'Someone who can only view reads, searches, copies and sends every note, and sets reminders of their own, but changes nothing. Someone who can edit writes, moves and deletes notes and sub-categories. Only the owner renames or deletes the category itself, or invites people.',
    'The round letter on a card is who edited the note last, and the foot of an open note says who and when. A line someone else changes while you read is tinted for a moment, and your cursor stays where it is.',
    'A dot marks a note someone else changed, and the tiles above it, until you open the note.',
    'Notices of changes, on the page where you share a category, turns its notices off or on for you, on all your devices. A notice names the person and the category, never the note.',
    'To leave a category someone shared with you, choose People in its menu, then Leave this category. It goes from your devices with its notes; what you added stays for the others.',
    'Activity, in the three dots at the top of a shared category, shows who did what in it.',
  ]),
  HelpTopic(Icons.lock_outline_rounded, 'Lock and private notes', [
    'Settings, Lock and private notes, locks KeepFlow: it asks who you are when you open it and when you come back. On a phone it asks for your fingerprint, face or screen lock. In a browser and on a computer it asks for a PIN of 4 to 8 digits that you choose.',
    'Ask again after says how long you can be away before it asks again: at once, or after 1, 5 or 15 minutes. The camera, a file picker or the share sheet that KeepFlow opens itself may take 2 minutes.',
    'While it is locked nothing of a note is on the screen, and a reminder says only "A reminder". On an Android phone reminders always say only that while the lock is on, because they ring with the app closed. The app switcher shows an empty card, and screenshots are not possible.',
    'Make private, in the menu of a note, hides what one note says. Its card shows the title and a lock, never its text, pictures or files. It opens after the same check, whether the lock is on or not, and private notes then stay open until you have been away for the time you chose.',
    'Search finds a private note by its title only, until private notes are open. A reminder on one says "A private note". Its history, sending it and saving a backup ask for the check first.',
    'In a shared category a private note is private for everyone who shares it. Each person passes the check of their own device.',
    'This guards the screen. It is not encryption: your notes are stored as before, on this device and in the cloud, and someone who can open the files of your device, or your account, can still read them. A backup file holds private notes as plain text.',
    'After five wrong PINs you wait 30 seconds, then longer each time. If you forget the PIN, choose Forgotten your PIN on the lock screen: signed in, this device is erased and your notes come back when you sign in again. Not signed in, only a backup file can bring them back.',
    'The PIN is for one device. It is never sent anywhere and is in no backup, so each of your devices has its own.',
  ]),
  HelpTopic(Icons.upload_file_rounded, 'Bring notes in from Google Keep and other files', [
    ...keepSteps,
    'KeepFlow first shows what is in the file: how many notes, lists and pictures, and what is left out and why. Nothing is added until you choose Import.',
    'Choose the category the notes go into. A label becomes a sub-category of it, and a note goes into the sub-category of its label. A note with several labels goes into the first by name, and its last line names the others. Switch the sub-categories off to have every note in the one category.',
    'Titles, words, ticks, pictures, recordings, pins, archived notes and the dates they were made and last edited come in. A colour becomes the nearest one here. Notes in the trash there stay out unless you ask for them.',
    'Bold and other formatting inside a note, reminders and the people a note was shared with do not come in: the file does not have the last two, and KeepFlow reads the words of a note plain.',
    'The import runs by itself with a bar that shows how far it is. You can leave the page and go on writing. Choosing the same file again adds nothing twice, and goes on where an import was stopped.',
    'Markdown and text files come in the same way, one note each, with the title from the first heading or the name of the file. Choose the pictures a Markdown file shows together with it.',
    'A zip exported from KeepFlow comes back as it was, categories and all. That is also how notes go from one account to another: export in the first, sign in to the other, and import.',
  ]),
  HelpTopic(Icons.file_download_outlined, 'Export and print', [
    'Export or print, in the menu of a note, makes a Markdown file, a plain text file or a PDF of it, or prints it. The PDF and the print keep the formatting, the ticks and the pictures.',
    'Import and export, in the main menu, puts everything, or one category with all under it, into one zip. Export is in the menu of a category too, and at the top while notes are chosen.',
    'The zip has a Markdown file for each note, in folders like your categories, and its pictures, videos and files in a folder beside it. Any program that reads text can open them.',
    'It also has a file called keepflow.json, which lets KeepFlow take everything back in exactly as it was, reminders too. Leave it in the zip.',
    'How big the zip will be shows before it starts. Files that are only in the cloud are fetched on the way, so stay online for those.',
    'Archived notes are in it. The trash and the history are not. Private notes ask for your check first, and are in the file as plain words.',
  ]),
  HelpTopic(Icons.cloud_sync_outlined, 'Backup', [
    'A backup restores this app as it was. An export is for reading your notes anywhere.',
    'Backup and restore saves every category and note to one file you can keep safe or move to another device.',
    'Private notes are in the file as plain text, so keep it where only you can reach it.',
    'Pictures, videos and files are not inside the backup file: only their names and places are. Signed in, they are safe in the cloud.',
    'Restoring replaces what is in the app with the backup.',
    'Signed in with Google, everything is also saved online and appears on your other devices.',
  ]),
];

class HowToUsePage extends StatelessWidget {
  const HowToUsePage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('How to use KeepFlow')),
      body: PageBody(
        maxWidth: 760,
        children: [
          Text(
            'KeepFlow keeps your notes and lists in categories. Everything is saved on this device and works without internet.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 16),
          for (final topic in helpTopics) TopicCard(topic),
        ],
      ),
    );
  }
}

/// One topic, opened by a tap; [open] starts it opened.
class TopicCard extends StatelessWidget {
  final HelpTopic topic;
  final bool open;
  const TopicCard(this.topic, {super.key, this.open = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          initiallyExpanded: open,
          shape: const Border(),
          collapsedShape: const Border(),
          leading: Icon(topic.icon, color: scheme.primary),
          title: Text(topic.title, style: t.titleMedium),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            for (var i = 0; i < topic.steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                      child: Text('${i + 1}', style: t.labelSmall?.copyWith(color: scheme.primary)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(topic.steps[i], style: t.bodyMedium)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
