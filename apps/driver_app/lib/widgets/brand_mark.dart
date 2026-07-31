import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';

class BrandMark extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool light;
  final double size;

  const BrandMark({super.key, this.title = 'RideX', this.subtitle, this.light = false, this.size = 42});

  @override
  Widget build(BuildContext context) {
    final titleColor = light ? Colors.white : (Theme.of(context).brightness == Brightness.dark ? Colors.white : AppTheme.ink);
    final subtitleColor = light ? Colors.white.withOpacity(.72) : AppTheme.textMuted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: size,
          width: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: light ? Colors.white : AppTheme.primary,
            boxShadow: [BoxShadow(color: AppTheme.primary.withOpacity(light ? .20 : .12), blurRadius: 14, offset: const Offset(0, 6))],
          ),
          child: Center(
            child: Text('R', style: TextStyle(color: light ? AppTheme.primary : Colors.white, fontWeight: FontWeight.w500, fontSize: size * .48)),
          ),
        ),
        const SizedBox(width: 11),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: titleColor, fontWeight: FontWeight.w400, fontSize: 23, letterSpacing: -.45)),
            if (subtitle != null)
              Text(subtitle!, style: TextStyle(color: subtitleColor, fontWeight: FontWeight.w300, fontSize: 12.5, height: 1.25)),
          ],
        ),
      ],
    );
  }
}
