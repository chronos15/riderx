import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';

enum AppButtonVariant { primary, secondary, ghost }

class AppButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;
  final AppButtonVariant variant;
  final double height;

  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.loading = false,
    this.icon,
    this.variant = AppButtonVariant.primary,
    this.height = 52,
  });

  bool get _enabled => onPressed != null && !loading;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = variant == AppButtonVariant.primary
        ? AppTheme.inverseButtonTextColor(context)
        : AppTheme.textColor(context);

    final radius = BorderRadius.circular(16);
    final borderColor = AppTheme.borderColor(context);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: _enabled ? 1 : .58,
      child: SizedBox(
        width: double.infinity,
        height: height,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            onTap: _enabled ? onPressed : null,
            child: Ink(
              decoration: BoxDecoration(
                color: variant == AppButtonVariant.primary
                    ? AppTheme.inverseButtonColor(context)
                    : variant == AppButtonVariant.secondary
                        ? AppTheme.softCardColor(context)
                        : Colors.transparent,
                borderRadius: radius,
                border: Border.all(
                  color: variant == AppButtonVariant.primary ? Colors.transparent : borderColor,
                ),
                boxShadow: variant == AppButtonVariant.primary && _enabled
                    ? [
                        BoxShadow(
                          color: Colors.black.withOpacity(isDark ? .28 : .16),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: Center(
                child: loading
                    ? SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(foreground),
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (icon != null) ...[
                            Icon(icon, size: 19, color: foreground),
                            const SizedBox(width: 9),
                          ],
                          Text(
                            label,
                            style: TextStyle(
                              color: foreground,
                              fontWeight: FontWeight.w400,
                              fontSize: 14.5,
                              letterSpacing: -.1,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
