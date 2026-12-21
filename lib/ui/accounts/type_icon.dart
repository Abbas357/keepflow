import 'package:flutter/material.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';

class TypeIcon extends StatelessWidget {
  final AccountType? type;
  final double size;

  const TypeIcon(this.type, {super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final t = type;
    if (t == null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: context.cash.muted, borderRadius: BorderRadius.circular(size / 4)),
        child: Icon(Icons.question_mark_rounded, size: size * 0.55, color: Colors.white),
      );
    }
    return createCompatVectorGraphic(
      loader: AssetBytesLoader(t.icon),
      width: size,
      height: size,
      excludeFromSemantics: true,
    );
  }
}

String typeLabel(Account a) => a.type?.label ?? 'Needs a newer app';
