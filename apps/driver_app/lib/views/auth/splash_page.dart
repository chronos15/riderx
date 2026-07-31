import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/supabase_service.dart';
import '../home/driver_home_page.dart';
import 'login_page.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 950), () {
      if (!mounted) return;
      final user = SupabaseService.client.auth.currentUser;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => user == null ? const LoginPage() : const DriverHomePage(),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    return Scaffold(
      body: Container(
        color: isDark ? AppTheme.darkBg : Colors.white,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 30, 28, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppTheme.textColor(context),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(Icons.directions_car_filled_rounded, color: isDark ? Colors.black : Colors.white),
                    ),
                    const SizedBox(width: 12),
                    Text('RideX Motorista', style: Theme.of(context).textTheme.titleLarge),
                  ],
                ),
                const Spacer(),
                Text('Dirija com controle\ne mais oportunidades.', style: Theme.of(context).textTheme.displaySmall),
                const SizedBox(height: 14),
                SizedBox(
                  width: 420,
                  child: Text(
                    'Fique online, receba chamadas próximas e acompanhe seus ganhos em um só lugar.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
                const SizedBox(height: 42),
                Container(
                  height: 170,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppTheme.softCardColor(context),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(child: CustomPaint(painter: _RoadPainter(isDark: isDark))),
                      Image.asset('assets/vehicles/car_top.png', height: 118, fit: BoxFit.contain),
                    ],
                  ),
                ),
                const Spacer(),
                const LinearProgressIndicator(
                  color: AppTheme.primary,
                  backgroundColor: Color(0x33276EF1),
                  minHeight: 4,
                ),
                const SizedBox(height: 12),
                Text('Preparando sua experiência...', style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoadPainter extends CustomPainter {
  final bool isDark;
  const _RoadPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = isDark ? const Color(0xFF333333) : const Color(0xFFDCDCDC)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final path = Path()
      ..moveTo(-20, size.height * .78)
      ..quadraticBezierTo(size.width * .40, size.height * .10, size.width + 20, size.height * .42);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _RoadPainter oldDelegate) => oldDelegate.isDark != isDark;
}
