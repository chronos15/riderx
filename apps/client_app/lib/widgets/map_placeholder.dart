import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:uber_client_app/core/maps/app_lat_lng.dart';
import '../core/theme/app_theme.dart';

class MapPlaceholder extends StatefulWidget {
  final LatLng? currentPosition;
  final LatLng? destination;
  final bool showRoute;
  final String? label;
  final List<LatLng> routePoints;
  final IconData vehicleIcon;
  final LatLng? vehiclePosition;
  final bool showVehicleMarker;

  const MapPlaceholder({
    super.key,
    this.currentPosition,
    this.destination,
    this.showRoute = false,
    this.label,
    this.routePoints = const [],
    this.vehicleIcon = Icons.directions_car_filled_rounded,
    this.vehiclePosition,
    this.showVehicleMarker = false,
  });

  @override
  State<MapPlaceholder> createState() => _MapPlaceholderState();
}

class _MapPlaceholderState extends State<MapPlaceholder> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(seconds: 7))..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final effectiveRoutePoints = widget.routePoints.length >= 2
        ? widget.routePoints
        : <LatLng>[
            if (widget.currentPosition != null) widget.currentPosition!,
            if (widget.destination != null) widget.destination!,
          ];

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xFF050A13), Color(0xFF0B1220), Color(0xFF101A2B)]
              : const [Color(0xFFF8FBFF), Color(0xFFF1F6FE), Color(0xFFEAF2FF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _ModernMapPainter(
                    isDark: isDark,
                    showRoute: widget.showRoute,
                    routePoints: effectiveRoutePoints,
                    progress: _controller.value,
                    vehicleIcon: widget.vehicleIcon,
                    showVehicleMarker:
                        widget.showVehicleMarker || widget.vehiclePosition != null,
                  ),
                ),
              ),
              if (widget.label != null)
                Positioned(
                  top: 76,
                  left: 24,
                  right: 24,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8.5),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xEE101724) : Colors.white.withOpacity(.94),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: isDark ? const Color(0xFF223049) : AppTheme.borderLight),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDark ? .20 : .055), blurRadius: 16, offset: const Offset(0, 7))],
                      ),
                      child: Text(
                        widget.label!,
                        style: TextStyle(
                          fontWeight: FontWeight.w300,
                          color: isDark ? const Color(0xFFDDE8FF) : AppTheme.primary,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ModernMapPainter extends CustomPainter {
  final bool isDark;
  final bool showRoute;
  final List<LatLng> routePoints;
  final double progress;
  final IconData vehicleIcon;
  final bool showVehicleMarker;

  _ModernMapPainter({
    required this.isDark,
    required this.showRoute,
    required this.routePoints,
    required this.progress,
    required this.vehicleIcon,
    required this.showVehicleMarker,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _drawBaseMap(canvas, size);

    final routePath = _buildRoutePath(size);
    if (showRoute) {
      _drawRoute(canvas, routePath);
      _drawRouteMarkers(canvas, routePath);
      if (showVehicleMarker) {
        _drawMovingVehicle(canvas, routePath);
      }
    } else {
      _drawIdleVehicles(canvas, size);
      _drawUserPulse(canvas, size);
    }
  }

  void _drawBaseMap(Canvas canvas, Size size) {
    final major = Paint()
      ..color = isDark ? const Color(0xFF172238) : const Color(0xFFDDE8F6)
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;
    final minor = Paint()
      ..color = isDark ? const Color(0xFF111B2E) : const Color(0xFFEFF5FC)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    for (int i = -2; i < 8; i++) {
      final y = size.height * (.08 + i * .13);
      canvas.drawLine(Offset(-30, y), Offset(size.width + 70, y + 96), i.isEven ? major : minor);
    }

    for (int i = -3; i < 8; i++) {
      final x = size.width * (.08 + i * .17);
      canvas.drawLine(Offset(x, -40), Offset(x + 118, size.height + 70), i.isOdd ? major : minor);
    }

    final soft = Paint()
      ..color = isDark ? const Color(0xFF0E1728) : Colors.white.withOpacity(.52)
      ..style = PaintingStyle.fill;
    for (int i = 0; i < 6; i++) {
      final cx = size.width * (.10 + i * .17);
      final cy = size.height * (.20 + (math.sin(i * 1.9) * .18 + .20));
      final rect = Rect.fromCenter(center: Offset(cx, cy), width: 42 + (i % 2) * 18, height: 28 + (i % 3) * 8);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(10)), soft);
    }

    final dotPaint = Paint()..color = AppTheme.primary.withOpacity(isDark ? .14 : .10);
    for (int i = 0; i < 18; i++) {
      final dx = (math.sin(i * 1.63) * .5 + .5) * size.width;
      final dy = (math.cos(i * 1.11) * .5 + .5) * size.height;
      canvas.drawCircle(Offset(dx, dy), 1.7, dotPaint);
    }
  }

  Path _buildRoutePath(Size size) {
    if (routePoints.length >= 2) {
      final safeTop = size.height * .15;
      final safeBottom = size.height * .72;
      final safeLeft = size.width * .12;
      final safeRight = size.width * .88;
      final minLat = routePoints.map((p) => p.latitude).reduce(math.min);
      final maxLat = routePoints.map((p) => p.latitude).reduce(math.max);
      final minLng = routePoints.map((p) => p.longitude).reduce(math.min);
      final maxLng = routePoints.map((p) => p.longitude).reduce(math.max);
      final latSpan = math.max((maxLat - minLat).abs(), .0008);
      final lngSpan = math.max((maxLng - minLng).abs(), .0008);

      Offset project(LatLng point) {
        final x = safeLeft + ((point.longitude - minLng) / lngSpan) * (safeRight - safeLeft);
        final y = safeTop + ((maxLat - point.latitude) / latSpan) * (safeBottom - safeTop);
        return Offset(x, y);
      }

      final path = Path()..moveTo(project(routePoints.first).dx, project(routePoints.first).dy);
      for (int i = 1; i < routePoints.length; i++) {
        final p = project(routePoints[i]);
        final prev = project(routePoints[i - 1]);
        final mid = Offset((prev.dx + p.dx) / 2, (prev.dy + p.dy) / 2);
        path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
      }
      final last = project(routePoints.last);
      path.lineTo(last.dx, last.dy);
      return path;
    }

    return Path()
      ..moveTo(size.width * .18, size.height * .66)
      ..cubicTo(size.width * .32, size.height * .44, size.width * .39, size.height * .61, size.width * .50, size.height * .42)
      ..cubicTo(size.width * .61, size.height * .24, size.width * .74, size.height * .36, size.width * .82, size.height * .20);
  }

  void _drawRoute(Canvas canvas, Path routePath) {
    final shadowPaint = Paint()
      ..color = AppTheme.primary.withOpacity(isDark ? .18 : .12)
      ..strokeWidth = 11
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final routePaint = Paint()
      ..color = isDark ? const Color(0xFF66A3FF) : AppTheme.primary
      ..strokeWidth = 5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final progressPaint = Paint()
      ..color = isDark ? Colors.white.withOpacity(.80) : Colors.white.withOpacity(.90)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(routePath, shadowPaint);
    canvas.drawPath(routePath, routePaint);

    final metric = routePath.computeMetrics().isEmpty ? null : routePath.computeMetrics().first;
    if (metric != null) {
      final length = metric.length;
      for (double d = 0; d < length; d += 18) {
        final dash = metric.extractPath(d, math.min(d + 7, length));
        canvas.drawPath(dash, progressPaint);
      }
    }
  }

  void _drawRouteMarkers(Canvas canvas, Path routePath) {
    final metrics = routePath.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final start = metric.getTangentForOffset(0)?.position;
    final end = metric.getTangentForOffset(metric.length)?.position;
    if (start == null || end == null) return;

    final ring = Paint()..color = isDark ? const Color(0xFF0B1220) : Colors.white;
    final startPaint = Paint()..color = AppTheme.primary;
    final endPaint = Paint()..color = isDark ? const Color(0xFFEAF2FF) : const Color(0xFF111827);

    canvas.drawCircle(start, 10, ring);
    canvas.drawCircle(start, 6, startPaint);
    canvas.drawCircle(end, 10, ring);
    canvas.drawCircle(end, 6, endPaint);
  }

  void _drawMovingVehicle(Canvas canvas, Path routePath) {
    final metrics = routePath.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final tangent = metric.getTangentForOffset(metric.length * progress);
    if (tangent == null) return;

    final pos = tangent.position;
    final angle = tangent.angle;

    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(angle);

    final bgRect = RRect.fromRectAndRadius(const Rect.fromLTWH(-17, -17, 34, 34), const Radius.circular(13));
    final shadow = Paint()..color = Colors.black.withOpacity(isDark ? .36 : .14);
    final bg = Paint()..color = isDark ? const Color(0xFFEAF2FF) : Colors.white;
    canvas.drawRRect(bgRect.shift(const Offset(0, 4)), shadow);
    canvas.drawRRect(bgRect, bg);

    final tp = TextPainter(textDirection: TextDirection.ltr);
    tp.text = TextSpan(
      text: String.fromCharCode(vehicleIcon.codePoint),
      style: TextStyle(
        fontFamily: vehicleIcon.fontFamily,
        package: vehicleIcon.fontPackage,
        fontSize: 20,
        color: AppTheme.primary,
      ),
    );
    tp.layout();
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  void _drawUserPulse(Canvas canvas, Size size) {
    final center = Offset(size.width * .50, size.height * .30);
    final pulse = Paint()..color = AppTheme.primary.withOpacity(.055 + math.sin(progress * math.pi * 2).abs() * .045);
    final ring = Paint()..color = AppTheme.primary.withOpacity(.10);
    canvas.drawCircle(center, 44 + math.sin(progress * math.pi * 2).abs() * 10, pulse);
    canvas.drawCircle(center, 18, ring);
    canvas.drawCircle(center, 8, Paint()..color = AppTheme.primary);
    canvas.drawCircle(center, 4, Paint()..color = Colors.white);
  }

  void _drawIdleVehicles(Canvas canvas, Size size) {
    final vehicles = [
      Offset(size.width * .18, size.height * .23),
      Offset(size.width * .78, size.height * .36),
      Offset(size.width * .30, size.height * .58),
    ];
    for (int i = 0; i < vehicles.length; i++) {
      final p = vehicles[i];
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate((i - 1) * .34);
      final rect = RRect.fromRectAndRadius(const Rect.fromLTWH(-14, -14, 28, 28), const Radius.circular(10));
      canvas.drawRRect(rect, Paint()..color = isDark ? const Color(0xFF111A2A) : Colors.white.withOpacity(.94));
      final icon = i == 1 ? Icons.two_wheeler_rounded : Icons.directions_car_filled_rounded;
      final tp = TextPainter(textDirection: TextDirection.ltr);
      tp.text = TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: 15, color: isDark ? const Color(0xFFDDE8FF) : AppTheme.ink),
      );
      tp.layout();
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ModernMapPainter oldDelegate) {
    return oldDelegate.isDark != isDark ||
        oldDelegate.showRoute != showRoute ||
        oldDelegate.progress != progress ||
        oldDelegate.routePoints != routePoints ||
        oldDelegate.vehicleIcon != vehicleIcon ||
        oldDelegate.showVehicleMarker != showVehicleMarker;
  }
}
