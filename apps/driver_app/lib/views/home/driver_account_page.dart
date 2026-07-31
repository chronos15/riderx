import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/auth_service.dart';
import '../auth/login_page.dart';
import 'driver_documents_page.dart';
import 'driver_profile_edit_page.dart';
import 'driver_vehicle_page.dart';
import 'earnings_page.dart';
import 'settings_page.dart';
import 'stripe_connect_page.dart';

class DriverAccountPage extends StatelessWidget {
  const DriverAccountPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(leading: const BackButton()),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 42),
        children: [
          Text('Conta', style: Theme.of(context).textTheme.displaySmall),
          const SizedBox(height: 28),
          _AccountRow(
            icon: Icons.directions_car_filled_outlined,
            title: 'Veículos',
            subtitle: 'Cadastre e escolha o veículo principal',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverVehiclePage()),
            ),
          ),
          _AccountRow(
            icon: Icons.badge_outlined,
            title: 'Documentos',
            subtitle: 'Envio e acompanhamento da aprovação',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverDocumentsPage()),
            ),
          ),
          _AccountRow(
            icon: Icons.account_balance_outlined,
            title: 'Recebimentos e conta bancária',
            subtitle: 'Configure uma vez; o Rider X faz os repasses automaticamente',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StripeConnectPage()),
            ),
          ),
          _AccountRow(
            icon: Icons.account_balance_wallet_outlined,
            title: 'Ganhos e repasses',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const EarningsPage()),
            ),
          ),
          _AccountRow(
            icon: Icons.calculate_outlined,
            title: 'Informações fiscais',
            onTap: () => _openInfo(
              context,
              'Informações fiscais',
              'Os comprovantes e relatórios das suas viagens ficam disponíveis na área de ganhos.',
            ),
          ),
          _AccountRow(
            icon: Icons.manage_accounts_outlined,
            title: 'Gerenciar conta',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverProfileEditPage()),
            ),
          ),
          _AccountRow(
            icon: Icons.edit_location_alt_outlined,
            title: 'Dados pessoais',
            subtitle: 'Nome, telefone, CPF e nascimento',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverProfileEditPage()),
            ),
          ),
          _AccountRow(
            icon: Icons.info_outline_rounded,
            title: 'Sobre',
            onTap: () => _openInfo(
              context,
              'RideX Motorista',
              'Aplicativo para gestão de viagens, documentos, veículos, ganhos e suporte.',
            ),
          ),
          _AccountRow(
            icon: Icons.lock_outline_rounded,
            title: 'Privacidade',
            onTap: () => _openInfo(
              context,
              'Privacidade',
              'Sua localização é usada durante o modo online e nas corridas ativas. Documentos são armazenados de forma privada.',
            ),
          ),
          _AccountRow(
            icon: Icons.settings_outlined,
            title: 'Configurações do app',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsPage()),
            ),
          ),
          const SizedBox(height: 18),
          Divider(color: AppTheme.borderColor(context)),
          const SizedBox(height: 6),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Sair da conta'),
            trailing: const Icon(Icons.logout_rounded),
            onTap: () async {
              await AuthService().signOut();
              if (!context.mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const LoginPage()),
                (_) => false,
              );
            },
          ),
        ],
      ),
    );
  }

  static void _openInfo(BuildContext context, String title, String message) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              Text(message, style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  const _AccountRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 17),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppTheme.borderColor(context)),
          ),
        ),
        child: Row(
          children: [
            SizedBox(width: 46, child: Icon(icon, size: 28)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}
