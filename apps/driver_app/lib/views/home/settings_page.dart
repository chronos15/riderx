import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/theme_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../services/driver_service.dart';
import '../../services/notification_service.dart';
import '../../services/navigation_preference_service.dart';
import '../../widgets/app_skeleton.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final DriverService driverService = DriverService();
  final pixKeyController = TextEditingController();
  final cardMachineController = TextEditingController();
  final payoutPixKeyController = TextEditingController();
  bool notificationsEnabled = true;
  bool rideNotifications = true;
  bool rideUpdates = true;
  bool documentNotifications = true;
  bool soundEnabled = true;
  String navigation = 'internal';
  bool navigationAutoOpen = true;
  bool loading = true;
  bool saving = false;
  String? error;
  Map<String, bool> paymentCapabilities = {
    'pix_postpaid_physical': false,
    'card_postpaid_physical': false,
    'cash_postpaid_physical': true,
  };
  Map<String, dynamic> stripeConnect = const {};
  bool asaasPayoutAvailable = false;
  bool payoutPixEnabled = false;
  String payoutPixKeyType = 'CPF';

  @override
  void initState() { super.initState(); _loadPreferences(); }

  @override
  void dispose() {
    pixKeyController.dispose();
    cardMachineController.dispose();
    payoutPixKeyController.dispose();
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    try {
      final results = await Future.wait<dynamic>([
        NotificationService.instance.preferences(),
        driverService.paymentCapabilities(),
        const NavigationPreferenceService().load(),
      ]);
      final value = results[0];
      final payment = results[1];
      final navigationPreference = results[2] as NavigationPreference;
      final items = payment['items'];
      final nextCapabilities = <String, bool>{...paymentCapabilities};
      if (items is List) {
        for (final raw in items) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          final key = _capabilityKey(
            '${item['method'] ?? ''}',
            '${item['payment_timing'] ?? ''}',
            '${item['payment_channel'] ?? ''}',
          );
          if (key.isNotEmpty) nextCapabilities[key] = item['enabled'] == true;
        }
      }
      if (!mounted) return;
      setState(() {
        notificationsEnabled = value['notifications_enabled'] != false;
        rideNotifications = value['ride_offers_enabled'] != false;
        rideUpdates = value['ride_updates_enabled'] != false;
        documentNotifications = value['account_enabled'] != false;
        soundEnabled = value['sound_enabled'] != false;
        navigation = navigationPreference.provider.storageValue;
        navigationAutoOpen = navigationPreference.autoOpen;
        paymentCapabilities = nextCapabilities;
        pixKeyController.text = '${payment['physical_pix_key'] ?? ''}';
        cardMachineController.text = '${payment['card_machine_label'] ?? ''}';
        payoutPixKeyController.text = '${payment['payout_pix_key'] ?? ''}';
        payoutPixEnabled = payment['payout_pix_enabled'] == true;
        payoutPixKeyType = '${payment['payout_pix_key_type'] ?? 'CPF'}'.isEmpty
            ? 'CPF'
            : '${payment['payout_pix_key_type']}';
        asaasPayoutAvailable = payment['asaas_payout_available'] == true;
        stripeConnect = payment['stripe_connect'] is Map
            ? Map<String, dynamic>.from(payment['stripe_connect'] as Map)
            : const {};
        loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> _savePreferences() async {
    setState(() { saving = true; error = null; });
    try {
      await const NavigationPreferenceService().save(
        provider: NavigationProviderValue.fromStorage(navigation),
        autoOpen: navigationAutoOpen,
      );
      await NotificationService.instance.savePreferences(
        notificationsEnabled: notificationsEnabled, rideUpdatesEnabled: rideUpdates,
        rideOffersEnabled: rideNotifications, accountEnabled: documentNotifications, soundEnabled: soundEnabled,
      );
      await driverService.savePaymentCapabilities(
        capabilities: paymentCapabilities.entries.map((entry) {
          final parts = entry.key.split('_');
          return <String, dynamic>{
            'method': parts[0],
            'payment_timing': parts[1],
            'payment_channel': parts[2],
            'enabled': entry.value,
          };
        }).toList(),
        physicalPixKey: pixKeyController.text.trim(),
        cardMachineLabel: cardMachineController.text.trim(),
        payoutPixEnabled: payoutPixEnabled,
        payoutPixKey: payoutPixKeyController.text.trim(),
        payoutPixKeyType: payoutPixKeyType,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Preferências atualizadas.')));
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  static String _capabilityKey(
    String method,
    String timing,
    String channel,
  ) => '${method}_${timing}_${channel}';

  void _setCapability(String key, bool value) {
    setState(() => paymentCapabilities = {
      ...paymentCapabilities,
      key: value,
    });
  }

  bool _enabled(String key) => paymentCapabilities[key] == true;

  Future<void> _testNotification() async {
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
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return Scaffold(
      appBar: AppBar(title: const Text('Configurações do app')),
      body: loading
          ? const AppSettingsSkeleton(
              padding: EdgeInsets.fromLTRB(24, 16, 24, 42),
            )
          : ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 42),
        children: [
          Text('Aparência', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTheme.softCardColor(context),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _ThemeChoice(
                    label: 'Sistema',
                    icon: Icons.brightness_auto_rounded,
                    selected: theme.mode == ThemeMode.system,
                    onTap: () => theme.setMode(ThemeMode.system),
                  ),
                ),
                Expanded(
                  child: _ThemeChoice(
                    label: 'Claro',
                    icon: Icons.light_mode_rounded,
                    selected: theme.mode == ThemeMode.light,
                    onTap: () => theme.setMode(ThemeMode.light),
                  ),
                ),
                Expanded(
                  child: _ThemeChoice(
                    label: 'Escuro',
                    icon: Icons.dark_mode_rounded,
                    selected: theme.mode == ThemeMode.dark,
                    onTap: () => theme.setMode(ThemeMode.dark),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
          Text('Notificações', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.notifications_active_outlined),
            title: const Text('Permitir notificações'),
            subtitle: Text(NotificationService.instance.available ? 'Receba chamadas mesmo com o app em segundo plano.' : 'Firebase ainda não foi configurado neste dispositivo.'),
            value: notificationsEnabled,
            onChanged: (value) => setState(() => notificationsEnabled = value),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.directions_car_outlined),
            title: const Text('Chamadas de corrida'),
            subtitle: const Text('Avisos de novas solicitações próximas'),
            value: rideNotifications,
            onChanged: notificationsEnabled ? (value) => setState(() => rideNotifications = value) : null,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.route_outlined),
            title: const Text('Atualizações da corrida'),
            subtitle: const Text('Cancelamento, início e conclusão da viagem'),
            value: rideUpdates,
            onChanged: notificationsEnabled ? (value) => setState(() => rideUpdates = value) : null,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.badge_outlined),
            title: const Text('Documentos e conta'),
            subtitle: const Text('Atualizações de aprovação e pendências'),
            value: documentNotifications,
            onChanged: notificationsEnabled
                ? (value) => setState(() => documentNotifications = value)
                : null,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.volume_up_outlined),
            title: const Text('Som das chamadas'),
            subtitle: const Text('Reproduzir alerta ao receber uma corrida'),
            value: soundEnabled,
            onChanged: notificationsEnabled ? (value) => setState(() => soundEnabled = value) : null,
          ),
          const SizedBox(height: 26),
          Text('Pagamentos aceitos', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          Text(
            'Corridas online já chegam pagas pela plataforma. Aqui você escolhe apenas o que aceita receber fisicamente no destino.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.softCardColor(context),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppTheme.borderColor(context)),
            ),
            child: Row(
              children: [
                Icon(
                  stripeConnect['transfers_enabled'] == true ||
                          (asaasPayoutAvailable && payoutPixEnabled && payoutPixKeyController.text.trim().isNotEmpty)
                      ? Icons.verified_rounded
                      : Icons.account_balance_outlined,
                  color: stripeConnect['transfers_enabled'] == true ||
                          (asaasPayoutAvailable && payoutPixEnabled && payoutPixKeyController.text.trim().isNotEmpty)
                      ? const Color(0xFF15803D)
                      : AppTheme.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    stripeConnect['transfers_enabled'] == true ||
                            (asaasPayoutAvailable && payoutPixEnabled && payoutPixKeyController.text.trim().isNotEmpty)
                        ? 'Repasse automático disponível. Cartões usam Stripe e o Pix pode ser enviado pelo Asaas.'
                        : 'Configure Stripe Connect ou uma chave Pix Asaas para receber corridas online.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          if (asaasPayoutAvailable) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.softCardColor(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.borderColor(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.pix_rounded),
                    title: const Text('Repasse automático via Asaas'),
                    subtitle: const Text(
                      'Receba seus ganhos de corridas Pix diretamente na chave cadastrada.',
                    ),
                    value: payoutPixEnabled,
                    onChanged: (value) => setState(() => payoutPixEnabled = value),
                  ),
                  if (payoutPixEnabled) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: const {'CPF','CNPJ','EMAIL','PHONE','EVP'}.contains(payoutPixKeyType)
                          ? payoutPixKeyType
                          : 'CPF',
                      decoration: const InputDecoration(
                        labelText: 'Tipo da chave para repasse',
                        prefixIcon: Icon(Icons.badge_outlined),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'CPF', child: Text('CPF')),
                        DropdownMenuItem(value: 'CNPJ', child: Text('CNPJ')),
                        DropdownMenuItem(value: 'EMAIL', child: Text('E-mail')),
                        DropdownMenuItem(value: 'PHONE', child: Text('Telefone')),
                        DropdownMenuItem(value: 'EVP', child: Text('Chave aleatória')),
                      ],
                      onChanged: (value) => setState(() => payoutPixKeyType = value ?? 'CPF'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: payoutPixKeyController,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: 'Chave Pix para repasse automático',
                        hintText: 'Use uma chave pertencente ao titular da conta',
                        prefixIcon: Icon(Icons.key_rounded),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Esta chave é usada somente nos repasses automáticos. O Pix físico pode continuar usando outra chave.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          _PaymentCapabilityCard(
            title: 'PIX físico',
            icon: Icons.pix_rounded,
            description: 'Receber no destino',
            options: [
              _CapabilityOption(
                label: 'Aceitar PIX físico',
                subtitle: 'O passageiro paga sua chave PIX ao finalizar',
                value: _enabled('pix_postpaid_physical'),
                onChanged: (value) =>
                    _setCapability('pix_postpaid_physical', value),
              ),
            ],
          ),
          if (_enabled('pix_postpaid_physical')) ...[
            const SizedBox(height: 10),
            TextField(
              controller: pixKeyController,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Chave PIX para recebimento físico',
                hintText: 'CPF, telefone, e-mail ou chave aleatória',
                prefixIcon: Icon(Icons.key_rounded),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _PaymentCapabilityCard(
            title: 'Cartão físico',
            icon: Icons.credit_card_rounded,
            description: 'Receber no destino',
            options: [
              _CapabilityOption(
                label: 'Aceitar cartão na maquininha',
                subtitle: 'Você cobra e confirma o NSU ao finalizar',
                value: _enabled('card_postpaid_physical'),
                onChanged: (value) =>
                    _setCapability('card_postpaid_physical', value),
              ),
            ],
          ),
          if (_enabled('card_postpaid_physical')) ...[
            const SizedBox(height: 10),
            TextField(
              controller: cardMachineController,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Identificação da maquininha',
                hintText: 'Ex.: Stone, PagBank ou Rede',
                prefixIcon: Icon(Icons.point_of_sale_rounded),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _PaymentCapabilityCard(
            title: 'Dinheiro',
            icon: Icons.payments_rounded,
            description: 'Sempre físico e pós-pago',
            options: [
              _CapabilityOption(
                label: 'Aceitar dinheiro',
                subtitle: 'Receber ao finalizar a viagem',
                value: _enabled('cash_postpaid_physical'),
                onChanged: (value) =>
                    _setCapability('cash_postpaid_physical', value),
              ),
            ],
          ),
          const SizedBox(height: 26),
          Text('Navegação', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          RadioListTile<String>(
            contentPadding: EdgeInsets.zero,
            value: 'internal',
            groupValue: navigation,
            title: const Text('Mapbox no Rider X'),
            subtitle: const Text('Navegação integrada sem sair do aplicativo'),
            onChanged: (value) => setState(() => navigation = value!),
          ),
          RadioListTile<String>(
            contentPadding: EdgeInsets.zero,
            value: 'waze',
            groupValue: navigation,
            title: const Text('Waze'),
            subtitle: const Text('Abrir rotas no Waze'),
            onChanged: (value) => setState(() => navigation = value!),
          ),
          RadioListTile<String>(
            contentPadding: EdgeInsets.zero,
            value: 'google_maps',
            groupValue: navigation,
            title: const Text('Google Maps'),
            subtitle: const Text('Abrir no modo carro ou duas rodas conforme a categoria'),
            onChanged: (value) => setState(() => navigation = value!),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.launch_rounded),
            title: const Text('Abrir automaticamente'),
            subtitle: const Text(
              'Ao aceitar e ao iniciar a viagem, abrir o navegador selecionado',
            ),
            value: navigationAutoOpen,
            onChanged: (value) => setState(() => navigationAutoOpen = value),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
              shape: const StadiumBorder(),
            ),
            onPressed: saving ? null : _savePreferences,
            icon: saving ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
            label: const Text('Salvar preferências'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
            onPressed: saving || !notificationsEnabled ? null : _testNotification,
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Enviar notificação de teste'),
          ),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ],
      ),
    );
  }
}

class _CapabilityOption {
  final String label;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _CapabilityOption({
    required this.label,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });
}

class _PaymentCapabilityCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final String? description;
  final List<_CapabilityOption> options;
  const _PaymentCapabilityCard({
    required this.title,
    required this.icon,
    required this.options,
    this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 8),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withOpacity(.09),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: AppTheme.primary, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Theme.of(context).textTheme.titleMedium),
                      if (description != null)
                        Text(description!, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final option in options)
            SwitchListTile.adaptive(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              dense: true,
              title: Text(option.label),
              subtitle: Text(option.subtitle),
              value: option.value,
              onChanged: option.onChanged,
            ),
          const SizedBox(height: 5),
        ],
      ),
    );
  }
}

class _ThemeChoice extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _ThemeChoice({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? AppTheme.cardColor(context) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: selected
              ? Border.all(color: AppTheme.borderColor(context))
              : null,
        ),
        child: Column(
          children: [
            Icon(icon, size: 22),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontWeight: selected ? FontWeight.w500 : FontWeight.w300,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
