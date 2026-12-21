import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../core/theme/app_theme.dart';

/// Google's consent message is shown first to people who must be asked (Europe, the UK and a few US states).
class Ads {
  Ads._();

  /// Debug and dev builds use Google's test banner: tapping your own live ads can get the AdMob account closed.
  static const _bannerUnit = 'ca-app-pub-3940256099942544/9214589741';

  static bool get supported => defaultTargetPlatform == TargetPlatform.android;

  static final ready = ValueNotifier<bool>(false);

  static final privacyOptionsRequired = ValueNotifier<bool>(false);

  static bool _started = false;

  /// Never throws: without ads the app works exactly the same.
  static Future<void> start() async {
    if (!supported || _started) return;
    _started = true;
    try {
      final asked = Completer<void>();
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () async {
          await ConsentForm.loadAndShowConsentFormIfRequired((error) {
            if (error != null && kDebugMode) {
              debugPrint('Ad consent form: ${error.message}');
            }
          });
          if (!asked.isCompleted) asked.complete();
        },
        (error) {
          // Offline, for example: use whatever was agreed last time.
          if (kDebugMode) {
            debugPrint('Ad consent update failed: ${error.message}');
          }
          if (!asked.isCompleted) asked.complete();
        },
      );
      await asked.future;
      privacyOptionsRequired.value =
          await ConsentInformation.instance
              .getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
      if (!await ConsentInformation.instance.canRequestAds()) return;
      await MobileAds.instance.initialize();
      ready.value = true;
    } catch (error) {
      if (kDebugMode) debugPrint('Ads are off: $error');
    }
  }

  static Future<void> showPrivacyOptions() async {
    if (!supported) return;
    await ConsentForm.showPrivacyOptionsForm((error) {
      if (error != null && kDebugMode) {
        debugPrint('Ad privacy options: ${error.message}');
      }
    });
    if (!ready.value && await ConsentInformation.instance.canRequestAds()) {
      await MobileAds.instance.initialize();
      ready.value = true;
    }
  }
}

/// Takes no space until an ad has loaded, so offline the screen looks as it always did.
class AdBanner extends StatefulWidget {
  const AdBanner({super.key});

  @override
  State<AdBanner> createState() => _AdBannerState();
}

class _AdBannerState extends State<AdBanner> {
  BannerAd? _ad;
  bool _loaded = false;
  int? _width;

  @override
  void initState() {
    super.initState();
    Ads.ready.addListener(_onReady);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onReady();
  }

  void _onReady() {
    if (!Ads.supported || !Ads.ready.value || !mounted) return;
    final width = MediaQuery.sizeOf(context).width.truncate();
    if (width == _width) return;
    _width = width;
    unawaited(_load(width));
  }

  Future<void> _load(int width) async {
    final size =
        await AdSize.getLargeAnchoredAdaptiveBannerAdSizeWithOrientation(
          MediaQuery.orientationOf(context),
          width,
        );
    if (size == null || !mounted || width != _width) return;
    final old = _ad;
    setState(() {
      _ad = null;
      _loaded = false;
    });
    await old?.dispose();
    final ad = BannerAd(
      adUnitId: Ads._bannerUnit,
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!mounted || !identical(ad, _ad)) return;
          setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          if (kDebugMode) debugPrint('Banner ad failed: ${error.message}');
          ad.dispose();
          if (mounted && identical(ad, _ad)) setState(() => _ad = null);
        },
      ),
    );
    _ad = ad;
    await ad.load();
  }

  @override
  void dispose() {
    Ads.ready.removeListener(_onReady);
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (ad == null || !_loaded) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.cash.hairline)),
      ),
      alignment: Alignment.center,
      child: SizedBox(
        width: ad.size.width.toDouble(),
        height: ad.size.height.toDouble(),
        child: AdWidget(ad: ad),
      ),
    );
  }
}
