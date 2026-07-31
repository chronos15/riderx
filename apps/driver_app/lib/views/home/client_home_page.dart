import 'package:flutter/material.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/map_placeholder.dart';
import '../profile/profile_page.dart';
import 'history_page.dart';
import 'settings_page.dart';

class DriverHomePage extends StatelessWidget {
  const DriverHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: MapPlaceholder()),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  FloatingActionButton.small(onPressed: () {}, child: const Icon(Icons.menu)),
                  FloatingActionButton.small(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfilePage())), child: const Icon(Icons.person_outline)),
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: AppCard(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Para onde vamos?', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500)),
                    const SizedBox(height: 14),
                    ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      tileColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                      leading: const Icon(Icons.search),
                      title: const Text('Digite seu destino'),
                      onTap: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Busca de destino entra na Etapa 2.'))),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.my_location), label: const Text('Usar minha localização')),
                    const SizedBox(height: 12),
                    AppButton(
                      label: 'Solicitar corrida',
                      onPressed: null,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HistoryPage())), child: const Text('Histórico')),
                        TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())), child: const Text('Configurações')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
