import 'package:flutter/widgets.dart';

class Ads {
  Ads._();

  static final privacyOptionsRequired = ValueNotifier<bool>(false);

  static Future<void> start() async {}

  static Future<void> showPrivacyOptions() async {}
}

class AdBanner extends StatelessWidget {
  const AdBanner({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
