import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../controllers/driver_controller.dart';
import '../../core/config/app_env.dart';
import '../../core/theme/app_theme.dart';
import '../../services/safety_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/ride_cancellation_sheet.dart';

class DriverSafetyPage extends StatefulWidget {
  const DriverSafetyPage({super.key});

  @override
  State<DriverSafetyPage> createState() => _DriverSafetyPageState();
}

class _DriverSafetyPageState extends State<DriverSafetyPage> {
  final SafetyService _service = SafetyService();
  List<Map<String, dynamic>> _incidents = const [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadIncidents();
  }

  Future<void> _loadIncidents() async {
    final rideId = context.read<DriverController>().activeRide?.id;
    if (rideId == null) return;
    try {
      final items = await _service.incidents(rideId: rideId);
      if (mounted) setState(() => _incidents = items);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final ride = controller.activeRide;
    if (ride == null) {
      return const Scaffold(body: Center(child: Text('Nenhuma corrida ativa.')));
    }
    final client = controller.activeClientData;
    final name = '${client?['name'] ?? 'Cliente'}';
    final status = ride.status;

    return Scaffold(
      appBar: AppBar(title: const Text('Segurança da corrida')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(24)),
            child: Row(children: [
              Container(width: 54, height: 54, decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF16A34A)), child: const Icon(Icons.shield_rounded, color: Colors.white, size: 30)),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Proteção durante a viagem', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('$name • ${_statusText(status)}', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
              ])),
            ]),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: AppTheme.cardColor(context), border: Border.all(color: AppTheme.borderColor(context)), borderRadius: BorderRadius.circular(22)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Dados da corrida', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              _InfoRow(icon: Icons.person_outline_rounded, label: 'Cliente', value: name),
              _InfoRow(icon: Icons.radio_button_checked_rounded, label: 'Partida', value: ride.pickupAddress ?? '-'),
              _InfoRow(icon: Icons.location_on_outlined, label: 'Destino', value: ride.destinationAddress ?? '-'),
              if (ride.status == 'driver_arrived') const _InfoRow(icon: Icons.pin_outlined, label: 'Embarque', value: 'Solicite o código de 4 dígitos do cliente'),
            ]),
          ),
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.6,
            children: [
              _Action(icon: Icons.share_location_rounded, label: 'Compartilhar viagem', onTap: _loading ? null : () => _share(ride.id)),
              _Action(icon: Icons.report_outlined, label: 'Relatar incidente', onTap: _loading ? null : () => _report(ride.id)),
              _Action(icon: Icons.emergency_rounded, label: 'SOS', color: const Color(0xFFEF4444), onTap: _loading ? null : () => _sos(ride.id)),
              _Action(icon: Icons.phone_in_talk_outlined, label: 'Ligar 190', onTap: () => launchUrl(Uri(scheme: 'tel', path: '190'))),
            ],
          ),
          if (_incidents.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: AppTheme.cardColor(context), border: Border.all(color: AppTheme.borderColor(context)), borderRadius: BorderRadius.circular(22)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Ocorrências registradas', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                ..._incidents.take(4).map((item) => ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.report_outlined), title: Text('${item['incident_type'] ?? 'Incidente'}'), subtitle: Text('${item['status'] ?? 'open'} • ${item['description'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis))),
              ]),
            ),
          ],
          const SizedBox(height: 20),
          AppButton(
            label: status == 'in_progress' ? 'Interromper por segurança' : 'Cancelar corrida',
            icon: Icons.close_rounded,
            variant: AppButtonVariant.secondary,
            onPressed: () async {
              final cancelled = await DriverRideCancellationSheet.show(context);
              if (cancelled && mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _share(String rideId) async {
    setState(() => _loading = true);
    try {
      final response = await _service.createShareToken(rideId);
      final share = response['share'];
      final token = share is Map ? '${share['token'] ?? ''}' : '';
      if (token.isEmpty) throw Exception('Token não retornado.');
      await Share.share('Acompanhe esta viagem: ${AppEnv.publicTrackingBaseUrl}/?rideToken=$token');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _report(String rideId) async {
    String type = 'unsafe_situation';
    String description = '';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setLocalState) => AlertDialog(
        title: const Text('Relatar incidente'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(value: type, items: const [
            DropdownMenuItem(value: 'unsafe_situation', child: Text('Situação insegura')),
            DropdownMenuItem(value: 'client_behavior', child: Text('Comportamento do cliente')),
            DropdownMenuItem(value: 'vehicle_issue', child: Text('Problema no veículo')),
            DropdownMenuItem(value: 'route_issue', child: Text('Problema com a rota')),
            DropdownMenuItem(value: 'other', child: Text('Outro')),
          ], onChanged: (value) => setLocalState(() => type = value ?? type), decoration: const InputDecoration(labelText: 'Tipo')),
          const SizedBox(height: 12),
          TextFormField(minLines: 3, maxLines: 5, onChanged: (value) => description = value, decoration: const InputDecoration(labelText: 'Descrição')),
        ])),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Enviar'))],
      )),
    );
    if (accepted != true || description.trim().isEmpty) return;
    setState(() => _loading = true);
    try {
      await _service.createIncident(rideId: rideId, incidentType: type, description: description.trim());
      await _loadIncidents();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Incidente registrado.')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sos(String rideId) async {
    final accepted = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      icon: const Icon(Icons.emergency_rounded, color: Color(0xFFEF4444), size: 42),
      title: const Text('Acionar SOS'),
      content: const Text('Um alerta crítico será registrado e vinculado à corrida.'),
      actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Voltar')), FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Acionar'))],
    ));
    if (accepted != true) return;
    setState(() => _loading = true);
    try {
      await _service.createIncident(rideId: rideId, incidentType: 'sos', description: 'SOS acionado pelo motorista durante a corrida.', severity: 'critical');
      await _loadIncidents();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _statusText(String status) {
    switch (status) {
      case 'driver_arriving': return 'indo buscar o cliente';
      case 'driver_arrived': return 'aguardando embarque';
      case 'in_progress': return 'corrida em andamento';
      default: return status;
    }
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _InfoRow({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, size: 20), const SizedBox(width: 10), SizedBox(width: 74, child: Text(label, style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300))), Expanded(child: Text(value, maxLines: 2, overflow: TextOverflow.ellipsis))]),
      );
}

class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final VoidCallback? onTap;
  const _Action({required this.icon, required this.label, this.color, this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18), child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [Icon(icon, color: color ?? AppTheme.textColor(context)), const SizedBox(width: 9), Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w500)))]))),
      );
}
