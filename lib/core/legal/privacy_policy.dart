/// After changing it, run `dart run tool/make_privacy_html.dart`: a test fails if web/privacy/index.html differs.
library;

class PolicySection {
  final String title;
  final String? intro;
  final List<String> bullets;
  final String? outro;

  const PolicySection(
    this.title, {
    this.intro,
    this.bullets = const [],
    this.outro,
  });
}

const privacyUpdated = '23 December 2026';
const privacyEmails = ['abbaskhan357@gmail.com', 'azaz.hussain619@gmail.com'];
const privacyUrl = 'https://abbas357.github.io/keepflow/privacy/';
const deleteAccountUrl = 'https://abbas357.github.io/keepflow/delete-account/';

const privacyIntro =
    'KeepFlow is a notes app for Android and the web, made by Abbas Khan & Syed Azaz Hussain Shah. This policy explains '
    'what the app collects, why, who can see it, how long it is kept and how you can delete it.';

const privacySections = <PolicySection>[
  PolicySection(
    'The short version',
    bullets: [
      'Until you sign in, your categories, notes and files stay on your device.',
      'To count users per country, the app sends a small usage record with no name and nothing you wrote in it. You can delete it in Settings.',
      'If you sign in with Google, your categories, notes and files are also stored in the cloud, so they stay safe and reach your other devices and the people you share with.',
      'KeepFlow shows no ads, and your data is not sold.',
    ],
  ),
  PolicySection(
    'What stays on your device',
    intro: 'These are kept in the app on your device:',
    bullets: [
      'Your categories and sub-categories, with the names, icons and colours you give them.',
      'Your notes: their titles and text, colours, which are pinned, private, archived or in the trash, and when each was written or changed.',
      'The pictures, videos and files you add to notes, as copies in the app\'s own storage, with their names, sizes and captions. A picture is made smaller first, and the place and camera details hidden inside it are left out. One your device cannot read, such as a HEIC photo in some browsers, is kept as an unchanged file, and the app tells you so. A video or any other file is kept exactly as it is, with whatever is inside it.',
      'Your reminders: which note or line each is about, when it rings, how it repeats, and when it was snoozed or done.',
      'What your notes said before they were changed: up to 50 earlier versions of each note, with when each was kept, so you can read one or put it back.',
      'A note you are typing that is not saved yet, kept with your settings so it is not lost if the app closes.',
      'Your name, if you enter it. If you sign in, it is shown to the people you share with, as described below.',
      'Which notes that others changed you have opened since, so a dot can mark the rest. This is never sent anywhere.',
      'Your settings, such as the theme and the order of the tiles on your home screen.',
      'If you use the lock: whether it is on, how soon it asks again, and, in a browser or on a computer, your PIN as a salted hash, which is a code the PIN is checked against and not the PIN itself. The PIN never leaves your device: it is not synced and is not in a backup file.',
      'Your last ten searches, so you can use them again. You can remove them, and they are never sent anywhere.',
    ],
    outro:
        'When you import notes from a file, such as one from another notes app, the file is read on your device and is not uploaded. '
        'The notes taken from it are then notes like any other. '
        'Backup files, exported notes, and copies of files you save, send, print or open in another app, go only where you choose. '
        'If backup is on in the settings of your Android phone, Android itself keeps a copy of the app\'s data in your Google '
        'account, as it does for other apps: your notes, but not the pictures, videos and files in them. You can switch that '
        'off in the settings of the phone.',
  ),
  PolicySection(
    'Usage statistics',
    intro:
        'To count how many people use KeepFlow in each country, the app sends the following to our cloud '
        'provider, Supabase, whether or not you have signed in:',
    bullets: [
      'A random ID created for this installation. It is not linked to your Google account.',
      'Your country, worked out on your device from your SIM, mobile network, time zone or language setting. The app does not use GPS and asks for no permission to do this.',
      'Your device type, for example Android or web.',
    ],
    outro:
        'Your name, email, categories and anything you write are never part of this. As with any internet '
        'connection, Supabase can see your IP address when the app connects; it is not stored with these '
        'statistics. You can see this information and delete it in Settings, under Usage statistics, which '
        'also stops the app sending it from that device.',
  ),
  PolicySection(
    'If you sign in with Google',
    intro: 'Signing in is optional. If you do, the following is stored in the cloud so your categories and notes stay in step on every device:',
    bullets: [
      'From Google: your name, email address, profile photo and account ID. KeepFlow never sees your Google password.',
      'Your categories and sub-categories, with their names, icons, colours and order, and when each was made, changed or deleted.',
      'Your notes, line by line, with their titles, colours, pins, place, who began each one, who edited it last, and when each was made, changed, archived or deleted.',
      'The pictures, videos and files in your notes, up to 50 MB each, with their names, types, sizes and captions, who added each and when. They are in private storage that only you and the people you share the category with can open.',
      'The earlier versions of your notes: what a note said before a change, when that was, and who made the change. Up to 50 are kept for a note, fewer as they get older, and none for longer than a year.',
      'In a category you share, a list of who made, changed, moved, archived, deleted or restored which note or sub-category, and when. It holds no words of any note, and each entry is kept for a year.',
      'The shared categories you turned notices off for.',
      'Your reminders: the note or line each is about, its time and repeat, who set it, and when it was done. One that repeats also keeps the name of your device\'s time zone, such as Europe/London, so it rings at the right time for everyone it is for. A snooze of a reminder that is for everyone stays on your device.',
    ],
  ),
  PolicySection(
    'Sharing a category',
    intro: 'Sharing happens only when you choose it:',
    bullets: [
      'People you share a category with can see it and everything in it, and can open and save the pictures, videos and files in its notes.',
      'They can also read what its notes said before they were changed, and see the list of who did what in it, with your name beside what you did. Each note shows who edited it last and when.',
      'When you move a note to another top category, the people who have that one can read it, with its earlier versions, and the people of the first no longer can.',
      'A note you make private is private for everyone who shares the category: each of them can still open it, after the check of their own device.',
      'A reminder you set is seen only by you, unless you set it for everyone who shares the category.',
      'When you invite someone by email, their address is stored so the invitation can reach them. An invitation can also be a QR code that you show them.',
      'Your name and email can be shown to the other members of a shared category.',
    ],
  ),
  PolicySection(
    'Notifications',
    bullets: [
      'On Android, after you sign in, your phone registers a notification token with Google\'s Firebase Cloud Messaging. It is stored with your account and removed when you sign out or turn these notifications off in Settings.',
      'When someone makes changes in a shared category, the other members are told who made changes and in which category. No title and nothing from a note is in the message. You can turn this off for each category. On Android it passes through Firebase.',
      'Reminders are shown by your device itself. The words of your note in them never pass through a server or Firebase.',
      'On the web, your browser shows notifications itself while the page is open.',
    ],
  ),
  PolicySection(
    'Permissions on Android',
    bullets: [
      'Internet: for sign-in, sync and usage statistics.',
      'Notifications: to tell you about changes in shared categories and about reminders.',
      'Run at startup: so reminders set for later are set again after the phone restarts.',
      'Camera: only when you choose to scan an invitation QR code, or to take a picture or a video for a note. Scanning reads the code on your device and keeps no picture. What you take for a note is kept in that note.',
      'Fingerprint and face: only if you use the lock or private notes. Your phone does the check itself and tells KeepFlow only whether it was passed. KeepFlow never sees your fingerprint or face.',
    ],
    outro: 'KeepFlow does not read your contacts, messages or precise location. It sees only the pictures, videos and files you pick yourself or share into it from another app, and asks for no access to the others.',
  ),
  PolicySection(
    'Who provides these services',
    bullets: [
      'Supabase stores the cloud data and runs sign-in. Its servers may be outside your country, so your data may be handled there.',
      'Google provides Google sign-in, and Firebase Cloud Messaging on Android.',
      'GitHub Pages hosts the web app and, like any web host, can see your IP address when you open it.',
    ],
    outro:
        'Your categories and what you keep in them are not sold or used for advertising, and they are not given '
        'to anyone else unless the law requires it.',
  ),
  PolicySection(
    'How your data is protected',
    intro:
        'Data travels over encrypted HTTPS connections. In the cloud, access rules let only you and the people '
        'you share a category with read it. Data on your device relies on your device\'s own security, such as '
        'its screen lock. The lock and private notes in KeepFlow guard the '
        'screen and are not encryption: notes are stored as before. No system is completely secure, so keep your device and Google account protected.',
  ),
  PolicySection(
    'How long data is kept, and deleting it',
    bullets: [
      'On your device: until you use Settings, Erase everything on this device, or remove the app. Signing out removes the copy on that device.',
      'In the cloud: until you delete your account, so your categories and notes are there when you sign in again. A note or category you delete waits in the trash for 30 days. After that, or when you delete it forever, its words are erased, its pictures, videos and files are removed from the cloud and from each device the next time it syncs, and it is kept only as an empty record marked as deleted, so the deletion can reach your other devices. A file you take out of a note is removed the same way after 30 days. That record is removed when your account is deleted.',
      'Earlier versions of a note: the words of a version are erased when it is thinned out as it ages, when it is a year old, and when its note is deleted forever. Like a note, it is then kept only as an empty record marked as deleted. The list of who did what in a shared category is kept for a year.',
      'Deleting your account: use Settings, Delete account in the app, or visit $deleteAccountUrl. It happens at once and cannot be undone. The files in the categories you own are removed too. Sub-categories, notes and files you added to categories other people own stay there. Technical logs at Supabase may mention your account until they expire shortly afterwards.',
      'Usage statistics: kept until you delete them in Settings, and removed when you delete your account. Removing the app does not remove them, so delete them in Settings first if you want them gone.',
    ],
  ),
  PolicySection(
    'Your choices',
    intro:
        'You can use KeepFlow without signing in, and sign out at any time. You can correct your details in the '
        'app, and email us to ask what we hold about you or to have it corrected or deleted.',
  ),
  PolicySection(
    'Children',
    intro:
        'KeepFlow is not directed at children under 13, and we do not knowingly collect their information. If '
        'you believe a child has used it, email us and we will delete what we hold.',
  ),
  PolicySection(
    'Changes to this policy',
    intro:
        'If this policy changes, the new version will appear in the app and at $privacyUrl with a new date at the top.',
  ),
  PolicySection(
    'Contact',
    intro: 'For questions or requests about your privacy, contact Abbas Khan or Syed Azaz Hussain Shah at abbaskhan357@gmail.com or azaz.hussain619@gmail.com.',
  ),
];
