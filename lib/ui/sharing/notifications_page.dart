import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../services/cloud_sync.dart';
import '../widgets/common.dart';
import 'invite_widgets.dart';

/// Shown only while signed in: nothing arrives otherwise.
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context) {
    final unread = context.watch<CloudSync?>()?.unread ?? 0;
    return IconButton(
      tooltip: unread == 0 ? 'Notifications' : '$unread unread notifications',
      onPressed: () => context.go(Routes.notifications),
      icon: Badge(
        isLabelVisible: unread > 0,
        backgroundColor: AppTheme.errorColor,
        textColor: Colors.white,
        // A larger one would hide the bell. The number is in the tooltip too.
        label: Text(
          unread > 99 ? '99+' : '$unread',
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
        ),
        child: Icon(unread > 0 ? Icons.notifications_rounded : Icons.notifications_none_rounded),
      ),
    );
  }
}

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final invitations = context.watch<CloudSync?>()?.invitations ?? const <Invitation>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: invitations.isEmpty
          ? const EmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'No notifications',
              message: 'When someone shares a category with you, the invitation shows here.',
            )
          : PageBody(
              maxWidth: 720,
              children: [
                for (final i in invitations)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: InvitationCard(invitation: i)),
              ],
            ),
    );
  }
}
