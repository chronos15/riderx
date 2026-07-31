import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';

class AppShimmer extends StatefulWidget {
  final Widget child;

  const AppShimmer({super.key, required this.child});

  @override
  State<AppShimmer> createState() => _AppShimmerState();
}

class _AppShimmerState extends State<AppShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? const Color(0xFF242424) : const Color(0xFFE8EAED);
    final highlight =
        dark ? const Color(0xFF373737) : const Color(0xFFF8F9FA);

    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            final travel = bounds.width * 2.4;
            final offset = -travel + (travel * 2 * _controller.value);
            return LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [base, highlight, base],
              stops: const [.25, .5, .75],
              transform: _SlidingGradientTransform(offset),
            ).createShader(bounds);
          },
          child: child,
        ),
      ),
    );
  }
}

class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;

  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 10,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

class AppListSkeleton extends StatelessWidget {
  final int itemCount;
  final EdgeInsetsGeometry padding;
  final bool showHeader;

  const AppListSkeleton({
    super.key,
    this.itemCount = 5,
    this.padding = const EdgeInsets.all(18),
    this.showHeader = false,
  });

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        children: [
          if (showHeader) ...[
            const SkeletonBox(width: 150, height: 28),
            const SizedBox(height: 10),
            const SkeletonBox(width: 245, height: 14),
            const SizedBox(height: 24),
          ],
          for (var index = 0; index < itemCount; index++) ...[
            _SkeletonCard(compact: index.isOdd),
            if (index != itemCount - 1) const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class AppSettingsSkeleton extends StatelessWidget {
  final EdgeInsetsGeometry padding;

  const AppSettingsSkeleton({
    super.key,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 20, 36),
  });

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        children: [
          const SkeletonBox(width: 132, height: 23),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppTheme.cardColor(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppTheme.borderColor(context)),
            ),
            child: const Column(
              children: [
                _SkeletonSettingRow(),
                SizedBox(height: 22),
                _SkeletonSettingRow(),
                SizedBox(height: 22),
                _SkeletonSettingRow(),
                SizedBox(height: 22),
                _SkeletonSettingRow(),
              ],
            ),
          ),
          const SizedBox(height: 28),
          const SkeletonBox(width: 110, height: 23),
          const SizedBox(height: 14),
          const SkeletonBox(height: 54, radius: 27),
          const SizedBox(height: 10),
          const SkeletonBox(height: 52, radius: 26),
        ],
      ),
    );
  }
}

class AppDetailSkeleton extends StatelessWidget {
  final EdgeInsetsGeometry padding;

  const AppDetailSkeleton({
    super.key,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 20, 36),
  });

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        children: [
          Container(
            height: 188,
            decoration: BoxDecoration(
              color: AppTheme.cardColor(context),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppTheme.borderColor(context)),
            ),
            padding: const EdgeInsets.all(18),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SkeletonBox(width: 52, height: 52, radius: 18),
                    SizedBox(width: 14),
                    Expanded(child: SkeletonBox(height: 18)),
                    SizedBox(width: 32),
                    SkeletonBox(width: 64, height: 24, radius: 12),
                  ],
                ),
                SizedBox(height: 24),
                SkeletonBox(height: 15),
                SizedBox(height: 10),
                SkeletonBox(width: 230, height: 13),
                SizedBox(height: 18),
                SkeletonBox(width: 150, height: 13),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _SkeletonMetric()),
              SizedBox(width: 12),
              Expanded(child: _SkeletonMetric()),
            ],
          ),
          const SizedBox(height: 14),
          const _SkeletonCard(compact: false),
          const SizedBox(height: 14),
          const SkeletonBox(height: 54, radius: 27),
        ],
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  final bool compact;

  const _SkeletonCard({required this.compact});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: compact ? 92 : 112,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Row(
        children: [
          SkeletonBox(
            width: compact ? 48 : 56,
            height: compact ? 48 : 56,
            radius: compact ? 16 : 18,
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 190, height: 16),
                SizedBox(height: 10),
                SkeletonBox(height: 12),
                SizedBox(height: 8),
                SkeletonBox(width: 115, height: 11),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SkeletonSettingRow extends StatelessWidget {
  const _SkeletonSettingRow();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        SkeletonBox(width: 40, height: 40, radius: 14),
        SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonBox(width: 170, height: 15),
              SizedBox(height: 8),
              SkeletonBox(height: 11),
            ],
          ),
        ),
        SizedBox(width: 18),
        SkeletonBox(width: 46, height: 26, radius: 13),
      ],
    );
  }
}

class _SkeletonMetric extends StatelessWidget {
  const _SkeletonMetric();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 98,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(width: 72, height: 12),
          SizedBox(height: 13),
          SkeletonBox(width: 105, height: 22),
        ],
      ),
    );
  }
}

class _SlidingGradientTransform extends GradientTransform {
  final double offset;

  const _SlidingGradientTransform(this.offset);

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    return Matrix4.translationValues(offset, 0, 0);
  }
}
