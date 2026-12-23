import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/config/brand.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../services/cloud_sync.dart';
import '../../services/install_report.dart';
import '../../services/notifier.dart';
import '../../state/app_controller.dart';
import '../../state/app_lock.dart';
import '../../core/utils/formatters.dart';
import '../../state/reminder_times.dart';
import '../../state/settings_controller.dart';
import '../lock/lock_actions.dart';
import '../parts.dart';
import '../widgets/common.dart';
import '../widgets/part.dart';
import 'profile_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  /// Only offered while signed out: signed in, everything would come back from the cloud.
  Future<void> _wipe(BuildContext context) async {
    final ok = await confirm(
      context,
      title: 'Erase everything on this device?',
      message: 'Every category and everything in it is erased from this device. This cannot be undone.',
      confirmLabel: 'Erase everything',
    );
    if (!ok || !context.mounted) return;
    await eraseDevice(context);
    if (context.mounted) toast(context, 'Everything on this device was erased');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final t = Theme.of(context).textTheme;
    final signedIn = context.watch<CloudSync?>()?.signedIn ?? false;
    final large = context.isPhone && context.textGrowth > 1.3;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: PageBody(
        maxWidth: 680,
        children: [
          _Group(
            title: 'Profile',
            children: [
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Your name'),
                subtitle: Text(s.name.isEmpty ? 'Not set' : s.name),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => openAdaptive(context, const ProfilePage(), height: 360),
              ),
            ],
          ),
          _Group(
            title: 'Appearance',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SegmentedButton<ThemeMode>(
                  // One under the other where large text leaves no room, and then not in a round frame.
                  direction: large ? Axis.vertical : Axis.horizontal,
                  style: large
                      ? SegmentedButton.styleFrom(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        )
                      : null,
                  segments: const [
                    ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
                    ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
                    ButtonSegment(
                      value: ThemeMode.system,
                      icon: Icon(Icons.brightness_auto_outlined),
                      label: Text('System'),
                    ),
                  ],
                  selected: {s.themeMode},
                  onSelectionChanged: (v) => s.setThemeMode(v.first),
                ),
              ),
            ],
          ),
          _Group(
            title: 'Dates',
            children: [
              PickTile(
                icon: Icons.calendar_view_week_outlined,
                title: 'Week starts on',
                choices: const {DateTime.monday: 'Monday', DateTime.saturday: 'Saturday', DateTime.sunday: 'Sunday'},
                value: s.weekStart,
                onPicked: s.setWeekStart,
              ),
            ],
          ),
          _Group(
            title: 'Reminders',
            children: [
              for (final (icon, label, minutes, set) in <(IconData, String, int, DayTimes Function(int))>[
                (
                  Icons.wb_twilight_rounded,
                  'Morning',
                  s.dayTimes.morning,
                  (m) => DayTimes(morning: m, afternoon: s.dayTimes.afternoon, evening: s.dayTimes.evening),
                ),
                (
                  Icons.wb_sunny_outlined,
                  'Afternoon',
                  s.dayTimes.afternoon,
                  (m) => DayTimes(morning: s.dayTimes.morning, afternoon: m, evening: s.dayTimes.evening),
                ),
                (
                  Icons.nightlight_outlined,
                  'Evening',
                  s.dayTimes.evening,
                  (m) => DayTimes(morning: s.dayTimes.morning, afternoon: s.dayTimes.afternoon, evening: m),
                ),
              ])
                ListTile(
                  leading: Icon(icon),
                  title: Text(label),
                  trailing: Text(
                    Fmt.time(DateTime(2026, 1, 1, 0, minutes)),
                    style: t.bodyMedium?.copyWith(color: context.tone.muted),
                  ),
                  onTap: () async {
                    if (!await loadPart(context, remindersPart) || !context.mounted) return;
                    final v = await chooseClock(context, TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
                    if (v != null) await s.setDayTimes(set(v.hour * 60 + v.minute));
                  },
                ),
            ],
          ),
          if (Notifier.supported && signedIn)
            _Group(
              title: 'Notifications',
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_outlined),
                  title: const Text('Changes in shared categories'),
                  subtitle: const Text('When someone you share a category with makes changes in it'),
                  value: s.notifyChanges,
                  onChanged: (v) async {
                    final cloud = context.read<CloudSync?>();
                    await s.setNotifyChanges(v);
                    await cloud?.updatePush();
                    if (v && !await Notifier.requestPermission() && context.mounted) {
                      toast(context, 'Allow notifications for KeepFlow in your phone or browser settings.');
                    }
                  },
                ),
              ],
            ),
          _Group(
            title: 'Lock',
            children: [
              ListTile(
                leading: const Icon(Icons.lock_outline_rounded),
                title: const Text('Lock and private notes'),
                subtitle: Text(
                  s.lockApp
                      ? 'On. Asks again ${afterWords(s.lockAfter)}'
                      : context.read<AppController>().lock.byPhone
                      ? 'Ask for your fingerprint, face or screen lock'
                      : 'Ask for a PIN',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push(Routes.lock),
              ),
            ],
          ),
          _Group(
            title: 'Pictures, videos and files',
            children: [
              ListTile(
                leading: const Icon(Icons.sd_storage_outlined),
                title: const Text('Room for files'),
                subtitle: const Text('What they take on this device and in the cloud'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push(Routes.room),
              ),
            ],
          ),
          _Group(
            title: 'Usage statistics',
            children: [
              _UsageStats(settings: s),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy policy'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push(Routes.privacyPolicy),
              ),
            ],
          ),
          if (!signedIn)
            _Group(
              title: 'Data',
              children: [
                ListTile(
                  leading: Icon(Icons.delete_forever_outlined, color: context.tone.late),
                  title: Text('Erase everything on this device', style: TextStyle(color: context.tone.late)),
                  subtitle: const Text('Every category and everything in it'),
                  onTap: () => _wipe(context),
                ),
              ],
            ),
          if (signedIn)
            _Group(
              title: 'Account',
              children: [
                ListTile(
                  leading: Icon(Icons.person_remove_outlined, color: context.tone.late),
                  title: Text('Delete account', style: TextStyle(color: context.tone.late)),
                  subtitle: const Text('Remove your account and everything in it from KeepFlow for good'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(Routes.deleteAccount),
                ),
              ],
            ),
          const SizedBox(height: 8),
          Text('$appName $appVersion', style: t.bodySmall, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class _UsageStats extends StatefulWidget {
  final SettingsController settings;

  const _UsageStats({required this.settings});

  @override
  State<_UsageStats> createState() => _UsageStatsState();
}

class _UsageStatsState extends State<_UsageStats> {
  bool _deleting = false;

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: 'Delete this information?',
      message:
          'It will be removed from the cloud, and this device will stop sending it. '
          'Your categories and notes are not affected.',
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    var deleted = false;
    try {
      await InstallReport.delete(widget.settings);
      deleted = true;
    } catch (_) {
      // Told below.
    }
    if (!mounted) return;
    setState(() => _deleting = false);
    toast(context, deleted ? 'Deleted' : 'Could not delete. Check the connection and try again.');
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    if (s.installStatsOff) {
      return const ListTile(
        leading: Icon(Icons.bar_chart_rounded),
        title: Text('Deleted'),
        subtitle: Text('This device no longer sends information for counting users per country.'),
      );
    }
    final t = Theme.of(context).textTheme;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 84, child: Text(label, style: t.bodySmall)),
          Expanded(child: SelectableText(value, style: t.bodyMedium)),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.bar_chart_rounded),
          title: const Text('Counting users per country'),
          subtitle: Text(
            '${s.installReported != null ? 'Sent' : 'Not sent yet'}: only this, never your name or notes.',
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(
            children: [
              row('Random ID', s.installId),
              row('Country', s.country ?? 'Not detected'),
              row('Device', InstallReport.platform),
            ],
          ),
        ),
        ListTile(
          enabled: !_deleting,
          leading: Icon(Icons.delete_outline_rounded, color: context.tone.late),
          title: Text('Delete this information', style: TextStyle(color: context.tone.late)),
          subtitle: const Text('Also stops this device sending it'),
          onTap: _delete,
        ),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _Group({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(title.toUpperCase(), style: t.labelSmall?.copyWith(letterSpacing: 1.1)),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: children),
          ),
        ],
      ),
    );
  }
}
