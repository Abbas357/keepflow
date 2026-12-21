import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/config/brand.dart';
import '../../core/config/cloud_config.dart';
import '../../services/cloud_sync.dart';
import '../../state/settings_controller.dart';
import '../parts.dart';
import '../widgets/part.dart';
import '../navigation/app_menu.dart';
import '../widgets/google_button.dart';

/// It can only be left through its buttons, so the choice between Google and offline is always made.
Future<void> showWelcome(BuildContext context) {
  return showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _WelcomeDialog(),
  );
}

class _WelcomeDialog extends StatefulWidget {
  const _WelcomeDialog();

  @override
  State<_WelcomeDialog> createState() => _WelcomeDialogState();
}

class _WelcomeDialogState extends State<_WelcomeDialog> {
  static const _benefits = [
    'Keep your data after reinstalling the app or changing your phone',
    'See the same data on all your devices',
    'Share a category and work in it with friends and family',
    'Get a notification when someone makes changes in a shared category',
  ];

  late final SettingsController _settings = context.read<SettingsController>();
  late final CloudSync? _cloud = context.read<CloudSync?>();
  late final _name = TextEditingController(text: _settings.name);
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _cloud?.addListener(_onCloud);
  }

  @override
  void dispose() {
    _cloud?.removeListener(_onCloud);
    _name.dispose();
    super.dispose();
  }

  bool get _canSignIn => (_cloud?.available ?? false) && CloudConfig.signInSupported;

  Future<void> _save() => _settings.setName(_name.text);

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    await _settings.setOnboarded();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _continueOffline() async {
    await _save();
    await _close();
  }

  /// Google's window must open straight from the tap, so the details are saved alongside it rather than waited for.
  void _continueWithGoogle() {
    unawaited(_save());
    signInWithGoogle(context, _cloud!);
  }

  void _onCloud() {
    if (_cloud?.signedIn ?? false) unawaited(_close());
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: BrandMark(size: 44)),
                      const SizedBox(height: 10),
                      Text('Welcome to KeepFlow', style: t.titleLarge, textAlign: TextAlign.center),
                      const SizedBox(height: 4),
                      Text(appTagline, style: t.bodyMedium, textAlign: TextAlign.center),
                      const SizedBox(height: 18),
                      TextField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: 'Your name',
                          helperText: 'Shown to the people you share categories with',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (_canSignIn) ...[
                        GoogleButton(onPressed: _continueWithGoogle),
                        const SizedBox(height: 10),
                      ],
                      FilledButton(
                        onPressed: _continueOffline,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        child: _canSignIn
                            ? const Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('Continue offline', textAlign: TextAlign.center),
                                  Text(
                                    'Google can be connected later via side menu',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400),
                                  ),
                                ],
                              )
                            : const Text('Continue'),
                      ),
                      const SizedBox(height: 18),
                      _OfflineNote(benefits: _canSignIn ? _benefits : const [], counted: _cloud?.available ?? false),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OfflineNote extends StatelessWidget {
  final List<String> benefits;

  /// Whether this build reports the anonymous install count, which needs the cloud.
  final bool counted;

  const _OfflineNote({required this.benefits, required this.counted});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.cloud_off_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'KeepFlow works offline. Everything is saved on this device.',
                  style: t.bodyMedium,
                ),
              ),
            ],
          ),
          if (benefits.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Sign in with Google to:', style: t.titleSmall),
            for (final b in benefits)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.check_rounded, size: 16, color: scheme.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(b, style: t.bodySmall)),
                  ],
                ),
              ),
          ],
          if (counted) ...[
            const SizedBox(height: 12),
            Text(
              'To count users per country, KeepFlow sends a random ID, your country and your device type. '
              'Never your name or your notes. You can delete it in Settings.',
              style: t.bodySmall,
            ),
          ],
          TextButton(
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: t.labelMedium,
            ),
            // Above this popup, which stays open underneath.
            onPressed: () async {
              if (!await loadPart(context, privacyPart) || !context.mounted) return;
              await Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute<void>(builder: (_) => privacyPolicyPage()),
              );
            },
            child: const Text('Privacy policy'),
          ),
        ],
      ),
    );
  }
}
