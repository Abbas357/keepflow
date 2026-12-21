import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/update_check.dart';
import '../../state/ledger_controller.dart';
import '../accounts/type_icon.dart';
import '../navigation/app_menu.dart';
import '../parts.dart';
import '../widgets/part.dart';
import 'home_page.dart';
import 'widgets/account_switcher.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // While loading there is no account yet; the cash book shows the spinner.
    final type = context.select<LedgerController, AccountType?>(
      (l) => l.current == null ? AccountType.expense : l.current!.type,
    );
    if (type == null || !type.ready) return UpdateNotice(type: type);
    if (type == AccountType.expense) return const HomePage();
    return PartView(
      typeParts[type]!,
      () => typeHome(type),
      key: ValueKey(type),
      frame: (body) => _TypeFrame(body: body),
    );
  }
}

/// The bar and the menu every account screen has, so the account can still be changed while its own screen is not there.
class _TypeFrame extends StatelessWidget {
  final Widget body;

  const _TypeFrame({required this.body});

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: phone ? const MenuButton() : null,
        titleSpacing: phone ? 0 : 20,
        title: const AccountTitle(),
      ),
      drawer: phone ? const AppMenu() : null,
      body: body,
    );
  }
}

/// It offers nothing that writes, so no cash entry can land in an account of another type.
class UpdateNotice extends StatelessWidget {
  final AccountType? type;

  const UpdateNotice({super.key, required this.type});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final kind = type == null ? 'made with a newer version of Cash Flow' : 'a ${type!.label}';
    return _TypeFrame(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TypeIcon(type, size: 72),
                const SizedBox(height: 18),
                Text('Update Cash Flow to open this account', style: t.titleMedium, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                  'This account is $kind, which this version of the app cannot open yet. '
                  'Its data is safe and stays as it is. Update the app to open it.',
                  style: t.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (kIsWeb)
                      FilledButton.icon(
                        onPressed: UpdateCheck.reload,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Reload the app'),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => showAccountSwitcher(context),
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('Open another account'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
