import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/theme_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_card.dart';
import 'payment_methods_page.dart';
import 'support_page.dart';
import 'notification_settings_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return Scaffold(
      appBar: AppBar(title: const Text('Configurações do app')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
        children: [
          Text('Aparência', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 14),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Tema do aplicativo', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                Text('Escolha entre o tema do sistema, claro ou escuro.', style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 18),
                SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_rounded), label: Text('Sistema')),
                    ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_rounded), label: Text('Claro')),
                    ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_rounded), label: Text('Escuro')),
                  ],
                  selected: {theme.mode},
                  onSelectionChanged: (selection) => theme.setMode(selection.first),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          Text('Preferências', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 14),
          _SettingsTile(
            icon: Icons.notifications_none_rounded,
            title: 'Notificações',
            subtitle: 'Alertas de corrida e atualizações em tempo real',
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationSettingsPage())),
          ),
          const SizedBox(height: 12),
          _SettingsTile(
            icon: Icons.credit_card_rounded,
            title: 'Formas de pagamento',
            subtitle: 'Dinheiro, Pix e cartão',
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PaymentMethodsPage())),
          ),
          const SizedBox(height: 12),
          _SettingsTile(
            icon: Icons.support_agent_rounded,
            title: 'Ajuda e suporte',
            subtitle: 'Abra chamados e acompanhe solicitações',
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SupportPage())),
          ),
          const SizedBox(height: 12),
          const _SettingsTile(icon: Icons.shield_outlined, title: 'Segurança', subtitle: 'Recursos para viagens e proteção da conta'),
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  const _SettingsTile({required this.icon, required this.title, required this.subtitle, this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: AppCard(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              height: 46,
              width: 46,
              decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(15)),
              child: Icon(icon, color: AppTheme.iconColor(context)),
            ),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: Theme.of(context).textTheme.titleMedium), const SizedBox(height: 4), Text(subtitle, style: Theme.of(context).textTheme.bodyMedium)])),
            if (onTap != null) Icon(Icons.chevron_right_rounded, color: AppTheme.mutedColor(context)),
          ],
        ),
      ),
    );
  }
}
