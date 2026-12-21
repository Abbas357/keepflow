import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/theme/app_theme.dart';

class CameraScanner extends StatefulWidget {
  final Future<String?> Function(String code) onCode;

  const CameraScanner({super.key, required this.onCode});

  @override
  State<CameraScanner> createState() => _CameraScannerState();
}

class _CameraScannerState extends State<CameraScanner> {
  static const _again = Duration(milliseconds: 1500);

  final _scanner = MobileScannerController();
  String? _lastCode;
  DateTime _lastAt = DateTime(2000);
  String _said = 'Point the camera at a barcode.';
  bool _busy = false;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  Future<void> _found(BarcodeCapture capture) async {
    if (_busy) return;
    for (final b in capture.barcodes) {
      final code = b.rawValue?.trim();
      if (code == null || code.isEmpty) continue;
      final now = DateTime.now();
      if (code == _lastCode && now.difference(_lastAt) < _again) return;
      _lastCode = code;
      _lastAt = now;
      _busy = true;
      final said = await widget.onCode(code);
      _busy = false;
      if (!mounted) return;
      if (said == null) {
        Navigator.of(context).pop();
      } else {
        setState(() => _said = said);
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan barcodes'),
        actions: [
          IconButton(
            tooltip: 'Torch',
            icon: const Icon(Icons.flashlight_on_outlined),
            onPressed: () => unawaited(_scanner.toggleTorch()),
          ),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
          const SizedBox(width: 8),
        ],
      ),
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _scanner,
            onDetect: _found,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'No camera could be opened. Type the code in the search box instead, '
                  'or use a barcode scanner plugged into this computer.',
                  style: t.bodyMedium?.copyWith(color: Colors.white),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: 260,
              height: 150,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(AppTheme.radius),
              ),
              child: Text(
                _said,
                style: t.bodyLarge?.copyWith(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
