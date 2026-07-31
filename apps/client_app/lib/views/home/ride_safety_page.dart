import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../controllers/ride_controller.dart';
import '../../core/config/app_env.dart';
import '../../core/theme/app_theme.dart';
import '../../services/safety_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/ride_cancellation_sheet.dart';
import 'support_page.dart';

class RideSafetyPage extends StatefulWidget {
  const RideSafetyPage({super.key});

  @override
  State<RideSafetyPage> createState() => _RideSafetyPageState();
}

class _RideSafetyPageState extends State<RideSafetyPage> {
  final SafetyService _service = SafetyService();
  List<Map<String, dynamic>> _contacts = const [];
  List<Map<String, dynamic>> _incidents = const [];
  bool _loading = true;
  bool _actionLoading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rideId = context.read<RideController>().currentRide?.id;
    try {
      final results = await Future.wait([
        _service.trustedContacts(),
        _service.incidents(rideId: rideId),
      ]);
      if (!mounted) return;
      setState(() {
        _contacts = results[0];
        _incidents = results[1];
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<RideController>();
    final ride = controller.currentRide;
    final request = controller.currentRequest;
    final driver = controller.driverProfileData;
    final vehicle = controller.vehicleData;
    final status = ride?.status ?? request?.status ?? 'searching';

    return Scaffold(
      appBar: AppBar(title: const Text('Central de segurança')),
      body: _loading
          ? const AppDetailSkeleton()
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
              children: [
                _SafetyHeader(status: status),
                const SizedBox(height: 16),
                if (ride != null) ...[
                  _DriverVehicleCard(driver: driver, vehicle: vehicle, boardingCode: controller.boardingCode),
                  const SizedBox(height: 16),
                  _ActionGrid(
                    onShare: _actionLoading ? null : () => _shareRide(ride.id),
                    onEmergency: _actionLoading ? null : () => _openEmergency(ride.id),
                    onIncident: _actionLoading ? null : () => _reportIncident(ride.id),
                    onSupport: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupportPage(rideId: ride.id))),
                  ),
                  const SizedBox(height: 16),
                ],
                _TrustedContactsCard(
                  contacts: _contacts,
                  onAdd: _editContact,
                  onEdit: _editContact,
                  onDelete: _deleteContact,
                ),
                if (_incidents.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _IncidentsCard(items: _incidents),
                ],
                if (ride != null && !['completed', 'cancelled'].contains(status)) ...[
                  const SizedBox(height: 20),
                  AppButton(
                    label: status == 'in_progress' ? 'Interromper por segurança' : 'Cancelar corrida',
                    icon: Icons.close_rounded,
                    variant: AppButtonVariant.secondary,
                    onPressed: () async {
                      final cancelled = await RideCancellationSheet.show(context);
                      if (cancelled && mounted) Navigator.of(context).pop();
                    },
                  ),
                ],
              ],
            ),
    );
  }

  Future<void> _shareRide(String rideId) async {
    setState(() => _actionLoading = true);
    try {
      final response = await _service.createShareToken(rideId);
      final share = response['share'];
      final token = share is Map ? '${share['token'] ?? ''}' : '';
      if (token.isEmpty) throw Exception('Token de compartilhamento não retornado.');
      final link = '${AppEnv.publicTrackingBaseUrl}/?rideToken=$token';
      await Share.share('Acompanhe minha viagem em tempo real: $link');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceAll('Exception:', '').trim())));
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  Future<void> _openEmergency(String rideId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.emergency_rounded, color: Color(0xFFEF4444), size: 42),
        title: const Text('Precisa de ajuda imediata?'),
        content: const Text('O app registrará um alerta crítico vinculado à corrida. Em emergência real, ligue para o serviço público responsável.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Registrar SOS')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _actionLoading = true);
    try {
      await _service.createIncident(rideId: rideId, incidentType: 'sos', description: 'SOS acionado pelo cliente durante a corrida.', severity: 'critical');
      await _load();
      if (!mounted) return;
      final call = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('SOS registrado'),
          content: const Text('Deseja abrir o discador para ligar 190?'),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Agora não')),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Ligar')),
          ],
        ),
      );
      if (call == true) await launchUrl(Uri(scheme: 'tel', path: '190'));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceAll('Exception:', '').trim())));
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  Future<void> _reportIncident(String rideId) async {
    String type = 'unsafe_situation';
    String description = '';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocalState) => AlertDialog(
          title: const Text('Relatar incidente'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: type,
                items: const [
                  DropdownMenuItem(value: 'unsafe_situation', child: Text('Situação insegura')),
                  DropdownMenuItem(value: 'vehicle_mismatch', child: Text('Veículo ou placa não conferem')),
                  DropdownMenuItem(value: 'harassment', child: Text('Comportamento inadequado')),
                  DropdownMenuItem(value: 'route_issue', child: Text('Problema com a rota')),
                  DropdownMenuItem(value: 'other', child: Text('Outro')),
                ],
                onChanged: (value) => setLocalState(() => type = value ?? type),
                decoration: const InputDecoration(labelText: 'Tipo'),
              ),
              const SizedBox(height: 12),
              TextFormField(minLines: 3, maxLines: 5, onChanged: (value) => description = value, decoration: const InputDecoration(labelText: 'Descreva o ocorrido')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Enviar')),
          ],
        ),
      ),
    );
    if (accepted != true || description.trim().isEmpty) return;
    setState(() => _actionLoading = true);
    try {
      await _service.createIncident(rideId: rideId, incidentType: type, description: description.trim());
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Incidente enviado para a equipe de segurança.')));
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  Future<void> _editContact([Map<String, dynamic>? contact]) async {
    String name = '${contact?['name'] ?? ''}';
    String phone = '${contact?['phone'] ?? ''}';
    String relationship = '${contact?['relationship'] ?? ''}';
    bool primary = contact?['is_primary'] == true;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocalState) => AlertDialog(
          title: Text(contact == null ? 'Novo contato de confiança' : 'Editar contato'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(initialValue: name, onChanged: (value) => name = value, decoration: const InputDecoration(labelText: 'Nome')),
            const SizedBox(height: 10),
            TextFormField(initialValue: phone, onChanged: (value) => phone = value, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Telefone')),
            const SizedBox(height: 10),
            TextFormField(initialValue: relationship, onChanged: (value) => relationship = value, decoration: const InputDecoration(labelText: 'Relação', hintText: 'Ex.: mãe, amigo')),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: primary, onChanged: (value) => setLocalState(() => primary = value), title: const Text('Contato principal')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Salvar')),
          ],
        ),
      ),
    );
    if (accepted != true || name.trim().isEmpty || phone.trim().isEmpty) return;
    await _service.saveTrustedContact(id: contact?['id']?.toString(), name: name.trim(), phone: phone.trim(), relationship: relationship.trim(), isPrimary: primary);
    await _load();
  }

  Future<void> _deleteContact(Map<String, dynamic> contact) async {
    final id = '${contact['id'] ?? ''}';
    if (id.isEmpty) return;
    await _service.deleteTrustedContact(id);
    await _load();
  }
}

class _SafetyHeader extends StatelessWidget {
  final String status;
  const _SafetyHeader({required this.status});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          Container(width: 54, height: 54, decoration: const BoxDecoration(color: Color(0xFF16A34A), shape: BoxShape.circle), child: const Icon(Icons.shield_rounded, color: Colors.white, size: 30)),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Sua segurança é prioridade', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('Status: ${_statusText(status)}', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
          ])),
        ]),
      );

  static String _statusText(String status) {
    switch (status) {
      case 'driver_arriving': return 'motorista a caminho';
      case 'driver_arrived': return 'motorista no local';
      case 'in_progress': return 'viagem em andamento';
      default: return status;
    }
  }
}

class _DriverVehicleCard extends StatelessWidget {
  final Map<String, dynamic>? driver;
  final Map<String, dynamic>? vehicle;
  final String? boardingCode;
  const _DriverVehicleCard({required this.driver, required this.vehicle, required this.boardingCode});

  @override
  Widget build(BuildContext context) {
    final name = '${driver?['name'] ?? 'Motorista'}';
    final plate = '${vehicle?['plate'] ?? 'Placa indisponível'}';
    final model = [vehicle?['brand'], vehicle?['model'], vehicle?['color']].where((item) => item != null && '$item'.trim().isNotEmpty).join(' • ');
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: AppTheme.cardColor(context), border: Border.all(color: AppTheme.borderColor(context)), borderRadius: BorderRadius.circular(22)),
      child: Column(children: [
        Row(children: [
          CircleAvatar(radius: 27, backgroundColor: AppTheme.softCardColor(context), child: const Icon(Icons.person_rounded)),
          const SizedBox(width: 13),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)), const SizedBox(height: 3), Text(model.isEmpty ? 'Veículo confirmado' : model, style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300))])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), decoration: BoxDecoration(border: Border.all(color: AppTheme.borderColor(context)), borderRadius: BorderRadius.circular(12)), child: Text(plate, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
        if (boardingCode != null && boardingCode!.isNotEmpty) ...[
          const SizedBox(height: 15),
          Divider(color: AppTheme.borderColor(context)),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Código de embarque'), Text(boardingCode!, style: const TextStyle(fontSize: 22, letterSpacing: 5, fontWeight: FontWeight.w700))]),
        ],
      ]),
    );
  }
}

class _ActionGrid extends StatelessWidget {
  final VoidCallback? onShare;
  final VoidCallback? onEmergency;
  final VoidCallback? onIncident;
  final VoidCallback? onSupport;
  const _ActionGrid({this.onShare, this.onEmergency, this.onIncident, this.onSupport});

  @override
  Widget build(BuildContext context) => GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 1.65,
        children: [
          _SafetyAction(icon: Icons.share_location_rounded, label: 'Compartilhar viagem', onTap: onShare),
          _SafetyAction(icon: Icons.emergency_rounded, label: 'SOS', color: const Color(0xFFEF4444), onTap: onEmergency),
          _SafetyAction(icon: Icons.report_outlined, label: 'Relatar incidente', onTap: onIncident),
          _SafetyAction(icon: Icons.support_agent_rounded, label: 'Suporte', onTap: onSupport),
        ],
      );
}

class _SafetyAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final VoidCallback? onTap;
  const _SafetyAction({required this.icon, required this.label, this.color, this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18), child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [Icon(icon, color: color ?? AppTheme.textColor(context)), const SizedBox(width: 10), Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w500)))]))),
      );
}

class _TrustedContactsCard extends StatelessWidget {
  final List<Map<String, dynamic>> contacts;
  final void Function([Map<String, dynamic>?]) onAdd;
  final void Function([Map<String, dynamic>?]) onEdit;
  final void Function(Map<String, dynamic>) onDelete;
  const _TrustedContactsCard({required this.contacts, required this.onAdd, required this.onEdit, required this.onDelete});

  static String _initial(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? '?' : trimmed.substring(0, 1).toUpperCase();
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: AppTheme.cardColor(context), border: Border.all(color: AppTheme.borderColor(context)), borderRadius: BorderRadius.circular(22)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Expanded(child: Text('Contatos de confiança', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))), IconButton(onPressed: () => onAdd(), icon: const Icon(Icons.add_rounded))]),
          if (contacts.isEmpty) Text('Adicione alguém para compartilhar rapidamente sua viagem.', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
          ...contacts.map((contact) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(child: Text(_initial('${contact['name'] ?? ''}'))),
                title: Text('${contact['name'] ?? ''}'),
                subtitle: Text('${contact['phone'] ?? ''}${contact['relationship'] == null ? '' : ' • ${contact['relationship']}'}'),
                trailing: PopupMenuButton<String>(onSelected: (value) => value == 'edit' ? onEdit(contact) : onDelete(contact), itemBuilder: (_) => const [PopupMenuItem(value: 'edit', child: Text('Editar')), PopupMenuItem(value: 'delete', child: Text('Excluir'))]),
              )),
        ]),
      );
}

class _IncidentsCard extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  const _IncidentsCard({required this.items});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: AppTheme.cardColor(context), border: Border.all(color: AppTheme.borderColor(context)), borderRadius: BorderRadius.circular(22)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Ocorrências desta viagem', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          ...items.take(4).map((item) => ListTile(contentPadding: EdgeInsets.zero, leading: Icon(item['severity'] == 'critical' ? Icons.emergency_rounded : Icons.report_outlined, color: item['severity'] == 'critical' ? const Color(0xFFEF4444) : null), title: Text('${item['incident_type'] ?? 'Incidente'}'), subtitle: Text('${item['status'] ?? 'open'} • ${item['description'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis))),
        ]),
      );
}
