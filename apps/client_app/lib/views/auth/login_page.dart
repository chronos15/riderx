import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/auth_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/brand_mark.dart';
import '../home/client_home_page.dart';
import 'forgot_password_page.dart';
import 'register_page.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    return Scaffold(
      body: _AuthBackground(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 470),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                children: [
                  const BrandMark(title: 'RideX', subtitle: 'Cliente'),
                  const SizedBox(height: 30),
                  Text('Bem-vindo de volta!', style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 8),
                  Text('Entre para solicitar sua corrida de forma rápida e segura.', style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 22),
                  const _CarHeroCard(title: 'Sua viagem começa aqui', subtitle: 'Mapa, preço e motorista em poucos toques.'),
                  const SizedBox(height: 24),
                  AppTextField(controller: emailController, label: 'E-mail ou telefone', hint: 'voce@email.com', icon: Icons.mail_outline_rounded, keyboardType: TextInputType.emailAddress),
                  const SizedBox(height: 14),
                  AppTextField(controller: passwordController, label: 'Senha', icon: Icons.lock_outline_rounded, suffixIcon: Icons.visibility_off_outlined, obscureText: true),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ForgotPasswordPage())),
                      child: const Text('Esqueci a senha'),
                    ),
                  ),
                  AppButton(
                    label: 'Entrar',
                    loading: auth.loading,
                    icon: Icons.arrow_forward_rounded,
                    onPressed: () async {
                      final ok = await auth.login(emailController.text.trim(), passwordController.text);
                      if (!context.mounted) return;
                      if (ok) {
                        Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const ClientHomePage()));
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(auth.error ?? 'Falha no login')));
                      }
                    },
                  ),
                  const SizedBox(height: 22),
                  const _SocialDivider(),
                  const SizedBox(height: 14),
                  Row(
                    children: const [
                      Expanded(child: _SocialButton(label: 'Google', icon: Icons.g_mobiledata_rounded)),
                      SizedBox(width: 12),
                      Expanded(child: _SocialButton(label: 'Apple', icon: Icons.apple_rounded)),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('Não tem uma conta?', style: Theme.of(context).textTheme.bodyMedium),
                      TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RegisterPage())), child: const Text('Cadastre-se')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AuthBackground extends StatelessWidget {
  final Widget child;
  const _AuthBackground({required this.child});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        children: [
          Positioned(
            top: -110,
            right: -100,
            child: Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                color: AppTheme.softCardColor(context),
                shape: BoxShape.circle,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _CarHeroCard extends StatelessWidget {
  final String title;
  final String subtitle;
  const _CarHeroCard({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            height: 78,
            width: 98,
            decoration: BoxDecoration(
              color: AppTheme.primary.withOpacity(.10),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(Icons.directions_car_filled_rounded, color: AppTheme.primary, size: 44),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SocialDivider extends StatelessWidget {
  const _SocialDivider();

  @override
  Widget build(BuildContext context) {
    return Row(children: [const Expanded(child: Divider()), Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('ou continue com', style: Theme.of(context).textTheme.bodyMedium)), const Expanded(child: Divider())]);
  }
}

class _SocialButton extends StatelessWidget {
  final String label;
  final IconData icon;
  const _SocialButton({required this.label, required this.icon});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: OutlinedButton.icon(
        onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Login social será ativado em uma próxima etapa.'))),
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w400)),
        style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
      ),
    );
  }
}
