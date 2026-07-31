import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/auth_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_text_field.dart';

class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final emailController = TextEditingController();
  bool loading = false;

  @override
  void dispose() {
    emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
              children: [
                Align(alignment: Alignment.centerLeft, child: IconButton.filledTonal(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded))),
                const SizedBox(height: 18),
                Container(
                  height: 86,
                  width: 86,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: AppTheme.primary.withOpacity(.10), borderRadius: BorderRadius.circular(22)),
                  child: const Icon(Icons.lock_reset_rounded, color: AppTheme.primary, size: 42),
                ),
                const SizedBox(height: 24),
                Text('Recuperar senha', style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 8),
                Text('Informe seu e-mail e enviaremos um link seguro para você voltar a acessar sua conta.', style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 24),
                AppCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      AppTextField(controller: emailController, label: 'E-mail', icon: Icons.mail_outline_rounded, keyboardType: TextInputType.emailAddress),
                      const SizedBox(height: 22),
                      AppButton(
                        label: 'Enviar link',
                        loading: loading,
                        icon: Icons.send_rounded,
                        onPressed: () async {
                          setState(() => loading = true);
                          await AuthService().resetPassword(emailController.text.trim());
                          if (!context.mounted) return;
                          setState(() => loading = false);
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link enviado se o e-mail estiver cadastrado.')));
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
