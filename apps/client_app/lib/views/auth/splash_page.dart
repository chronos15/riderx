import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/supabase_service.dart';
import '../../widgets/brand_mark.dart';
import '../home/client_home_page.dart';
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
    Future.delayed(const Duration(milliseconds: 950), () {
      if (!mounted) return;
      final user = SupabaseService.client.auth.currentUser;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => user == null ? const LoginPage() : const ClientHomePage(),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final foreground = AppTheme.textColor(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BrandMark(light: isDark),
              const Spacer(),
              Center(
                child: Container(
                  width: 230,
                  height: 230,
                  decoration: BoxDecoration(
                    color: AppTheme.softCardColor(context),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Image.asset(
                      'assets/vehicles/car_top.png',
                      width: 172,
                      height: 120,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
              const Spacer(),
              Text(
                'Mobilidade para o seu dia a dia.',
                style: Theme.of(context).textTheme.headlineLarge,
              ),
              const SizedBox(height: 12),
              Text(
                'Solicite sua viagem, acompanhe o motorista e gerencie sua conta em uma experiência simples.',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 34),
              LinearProgressIndicator(
                color: foreground,
                backgroundColor: AppTheme.borderColor(context),
                minHeight: 3,
                borderRadius: BorderRadius.circular(999),
              ),
              const SizedBox(height: 12),
              Text('Preparando sua experiência...', style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}
