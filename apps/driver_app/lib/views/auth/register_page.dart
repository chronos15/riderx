import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/auth_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_text_field.dart';

class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key});

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final nameController = TextEditingController();
  final emailController = TextEditingController();
  final phoneController = TextEditingController();
  final passwordController = TextEditingController();

  @override
  void dispose() {
    nameController.dispose();
    emailController.dispose();
    phoneController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton.filledTonal(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded)),
                ),
                const SizedBox(height: 16),
                Text('Criar conta de motorista', style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 8),
                Text('Complete seu cadastro para enviar documentos, cadastrar veículo e aguardar aprovação.', style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 24),
                AppCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      AppTextField(controller: nameController, label: 'Nome completo', icon: Icons.person_outline_rounded),
                      const SizedBox(height: 14),
                      AppTextField(controller: emailController, label: 'E-mail', icon: Icons.mail_outline_rounded, keyboardType: TextInputType.emailAddress),
                      const SizedBox(height: 14),
                      AppTextField(controller: phoneController, label: 'Telefone', icon: Icons.phone_outlined, keyboardType: TextInputType.phone),
                      const SizedBox(height: 14),
                      AppTextField(controller: passwordController, label: 'Senha', icon: Icons.lock_outline_rounded, suffixIcon: Icons.visibility_off_outlined, obscureText: true),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Container(height: 22, width: 22, decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.circular(7)), child: const Icon(Icons.check_rounded, color: Colors.white, size: 16)),
                          const SizedBox(width: 10),
                          Expanded(child: Text('Aceito os Termos de Uso e Política de Privacidade.', style: Theme.of(context).textTheme.bodyMedium)),
                        ],
                      ),
                      const SizedBox(height: 22),
                      AppButton(
                        label: 'Cadastrar motorista',
                        icon: Icons.person_add_alt_1_rounded,
                        loading: auth.loading,
                        onPressed: () async {
                          final ok = await auth.register(nameController.text.trim(), emailController.text.trim(), passwordController.text);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Cadastro criado. Confirme seu e-mail se necessário.' : auth.error ?? 'Erro no cadastro')));
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('Já tem uma conta?', style: Theme.of(context).textTheme.bodyMedium),
                    TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Entrar')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
