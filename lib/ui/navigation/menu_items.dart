import 'package:flutter/material.dart';

import '../../core/routing/app_router.dart';

class MenuItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final String path;

  final String keywords;

  final bool signedInOnly;

  const MenuItem(
    this.icon,
    this.selectedIcon,
    this.label,
    this.path, {
    this.keywords = '',
    this.signedInOnly = false,
  });

  bool isCurrent(String location) => path == Routes.home ? Routes.isPlace(location) : location == path;
}

class MenuSection {
  final String? title;
  final List<MenuItem> items;
  const MenuSection(this.title, this.items);
}

const menu = [
  MenuSection(null, [
    MenuItem(Icons.home_outlined, Icons.home_rounded, 'Home', Routes.home, keywords: 'start categories tiles'),
  ]),
  MenuSection('Notes', [
    MenuItem(
      Icons.sticky_note_2_outlined,
      Icons.sticky_note_2_rounded,
      'All notes',
      Routes.notes,
      keywords: 'every note list everything recent',
    ),
    MenuItem(
      Icons.notifications_none_rounded,
      Icons.notifications_rounded,
      'Reminders',
      Routes.reminders,
      keywords: 'remind bell alarm due overdue today snooze later',
    ),
    MenuItem(
      Icons.file_copy_outlined,
      Icons.file_copy_rounded,
      'Templates',
      Routes.templates,
      keywords: 'template shopping list packing meeting to do copy new from',
    ),
    MenuItem(
      Icons.archive_outlined,
      Icons.archive_rounded,
      'Archive',
      Routes.archive,
      keywords: 'archived notes put away',
    ),
    MenuItem(
      Icons.delete_outline_rounded,
      Icons.delete_rounded,
      'Trash',
      Routes.trash,
      keywords: 'deleted notes categories restore empty bin',
    ),
  ]),
  MenuSection('Manage', [
    MenuItem(
      Icons.group_outlined,
      Icons.group_rounded,
      'Sharing',
      Routes.sharing,
      keywords: 'invitations invite people members shared with me qr email',
      signedInOnly: true,
    ),
    MenuItem(
      Icons.import_export_rounded,
      Icons.import_export_rounded,
      'Import and export',
      Routes.transfer,
      keywords: 'google keep takeout markdown text pdf zip file bring in take out move account',
    ),
    MenuItem(
      Icons.cloud_sync_outlined,
      Icons.cloud_sync_rounded,
      'Backup and restore',
      Routes.backup,
      keywords: 'save file copy cloud sync',
    ),
  ]),
  MenuSection('App', [
    MenuItem(
      Icons.settings_outlined,
      Icons.settings_rounded,
      'Settings',
      Routes.settings,
      keywords: 'theme profile name week notices',
    ),
    MenuItem(
      Icons.help_outline_rounded,
      Icons.help_rounded,
      'Help',
      Routes.help,
      keywords: 'faq version about guide how to use tutorial keyboard shortcuts keys',
    ),
  ]),
];

Iterable<MenuItem> menuItems() => menu.expand((s) => s.items);
