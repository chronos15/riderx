import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/auth_service.dart';
import 'driver_account_page.dart';
import 'driver_documents_page.dart';
import 'driver_vehicle_page.dart';
import 'settings_page.dart';

class DriverMenuPage extends StatelessWidget {
  final ValueChanged<int> onOpenTab;
  const DriverMenuPage({super.key, required this.onOpenTab});

  @override
  Widget build(BuildContext context) {
    final user = AuthService().currentUser;
    final metadataName = user?.userMetadata?['name']?.toString().trim();
    final email = user?.email ?? 'motorista@ridex.app';
    final name = metadataName?.isNotEmpty == true
        ? metadataName!
        : email.split('@').first.replaceAll('.', ' ');

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 34,
                backgroundColor: AppTheme.softCardColor(context),
                child: const Icon(Icons.person_rounded, size: 34),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  _capitalize(name),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 38),
          _BigMenuLink(label: 'Descubra', onTap: () => onOpenTab(1)),
          _BigMenuLink(label: 'Carteira', onTap: () => onOpenTab(2)),
          _BigMenuLink(
            label: 'Conta',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverAccountPage()),
            ),
          ),
          const SizedBox(height: 22),
          Divider(color: AppTheme.borderColor(context)),
          const SizedBox(height: 22),
          _SmallMenuLink(
            label: 'Veículos',
            icon: Icons.directions_car_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverVehiclePage()),
            ),
          ),
          _SmallMenuLink(
            label: 'Documentos',
            icon: Icons.badge_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverDocumentsPage()),
            ),
          ),
          _SmallMenuLink(
            label: 'Configurações do app',
            icon: Icons.settings_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsPage()),
            ),
          ),
          _SmallMenuLink(
            label: 'Ajuda',
            icon: Icons.help_outline_rounded,
            onTap: () => onOpenTab(3),
          ),
        ],
      ),
    );
  }

  static String _capitalize(String value) {
    return value
        .split(' ')
        .where((part) => part.isNotEmpty)
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' ');
  }
}

class _BigMenuLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _BigMenuLink({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Text(label, style: Theme.of(context).textTheme.displaySmall),
        ),
      );
}

class _SmallMenuLink extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _SmallMenuLink({required this.label, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(label, style: Theme.of(context).textTheme.titleMedium),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      );
}
