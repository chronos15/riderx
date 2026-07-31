import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/notification_service.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_skeleton.dart';

class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key});
  @override State<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage> {
  bool loading = true;
  bool saving = false;
  bool enabled = true;
  bool rideUpdates = true;
  bool accountUpdates = true;
  bool sound = true;
  String? error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final value = await NotificationService.instance.preferences();
      if (!mounted) return;
      setState(() {
        enabled = value['notifications_enabled'] != false;
        rideUpdates = value['ride_updates_enabled'] != false;
        accountUpdates = value['account_enabled'] != false;
        sound = value['sound_enabled'] != false;
        loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> _save() async {
    setState(() { saving = true; error = null; });
    try {
      await NotificationService.instance.savePreferences(
        notificationsEnabled: enabled, rideUpdatesEnabled: rideUpdates,
        rideOffersEnabled: false, accountEnabled: accountUpdates, soundEnabled: sound,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Preferências de notificação atualizadas.')));
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _test() async {
    setState(() { saving = true; error = null; });
    try {
      final result = await NotificationService.instance.sendTest();
      final push = result['push'] is Map ? result['push'] as Map : const {};
      final sent = push['sent'] ?? 0;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sent > 0 ? 'Notificação de teste enviada.' : 'Nenhum dispositivo elegível. Verifique a permissão e as preferências.')));
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    finally { if (mounted) setState(() => saving = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notificações')),
    body: loading
      ? const AppSettingsSkeleton()
      : ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
          children: [
            AppCard(child: Column(children: [
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero, value: enabled,
                secondary: const Icon(Icons.notifications_active_outlined),
                title: const Text('Permitir notificações'),
                subtitle: Text(NotificationService.instance.available ? 'Receba alertas mesmo com o app em segundo plano.' : 'Firebase ainda não foi configurado neste dispositivo.'),
                onChanged: (value) => setState(() => enabled = value),
              ),
              const Divider(height: 24),
              SwitchListTile.adaptive(contentPadding: EdgeInsets.zero, value: rideUpdates, onChanged: enabled ? (value) => setState(() => rideUpdates = value) : null, secondary: const Icon(Icons.route_outlined), title: const Text('Atualizações da corrida'), subtitle: const Text('Aceite, chegada, início, cancelamento e finalização.')),
              SwitchListTile.adaptive(contentPadding: EdgeInsets.zero, value: accountUpdates, onChanged: enabled ? (value) => setState(() => accountUpdates = value) : null, secondary: const Icon(Icons.person_outline_rounded), title: const Text('Conta e segurança'), subtitle: const Text('Avisos importantes sobre sua conta.')),
              SwitchListTile.adaptive(contentPadding: EdgeInsets.zero, value: sound, onChanged: enabled ? (value) => setState(() => sound = value) : null, secondary: const Icon(Icons.volume_up_outlined), title: const Text('Som'), subtitle: const Text('Reproduzir som nos alertas.')),
            ])),
            if (error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 22),
            FilledButton.icon(onPressed: saving ? null : _save, icon: saving ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded), label: const Text('Salvar preferências'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), shape: const StadiumBorder(), backgroundColor: AppTheme.primary)),
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: saving || !enabled ? null : _test, icon: const Icon(Icons.notifications_active_outlined), label: const Text('Enviar notificação de teste'), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: const StadiumBorder())),
          ],
        ),
  );
}
