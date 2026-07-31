import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../controllers/driver_controller.dart';
import '../core/theme/app_theme.dart';
import 'app_button.dart';
import 'app_skeleton.dart';

class DriverRideCancellationSheet extends StatefulWidget {
  const DriverRideCancellationSheet({super.key});

  static Future<bool> show(BuildContext context) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChangeNotifierProvider.value(
        value: context.read<DriverController>(),
        child: const DriverRideCancellationSheet(),
      ),
    );
    return result == true;
  }

  @override
  State<DriverRideCancellationSheet> createState() => _DriverRideCancellationSheetState();
}

class _DriverRideCancellationSheetState extends State<DriverRideCancellationSheet> {
  late Future<Map<String, dynamic>> _future;
  String? _selectedCode;
  String _detail = '';
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _future = context.read<DriverController>().cancellationOptions();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .9),
      padding: EdgeInsets.fromLTRB(22, 12, 22, 20 + bottom),
      decoration: BoxDecoration(color: AppTheme.cardColor(context), borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
      child: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(
              height: 310,
              child: AppShimmer(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(child: SkeletonBox(width: 42, height: 4, radius: 99)),
                    SizedBox(height: 22),
                    SkeletonBox(width: 180, height: 24),
                    SizedBox(height: 10),
                    SkeletonBox(height: 13),
                    SizedBox(height: 24),
                    SkeletonBox(height: 54, radius: 16),
                    SizedBox(height: 10),
                    SkeletonBox(height: 54, radius: 16),
                    SizedBox(height: 10),
                    SkeletonBox(height: 54, radius: 16),
                  ],
                ),
              ),
            );
          }
          if (snapshot.hasError) return SizedBox(height: 280, child: Center(child: Text(snapshot.error.toString(), textAlign: TextAlign.center)));
          final items = (snapshot.data?['items'] as List? ?? const []).map((item) => Map<String, dynamic>.from(item as Map)).toList();
          final selected = items.cast<Map<String, dynamic>?>().firstWhere((item) => item?['code'] == _selectedCode, orElse: () => null);
          final requiresDetail = selected?['requires_detail'] == true;
          final inProgress = snapshot.data?['status'] == 'in_progress';
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: AppTheme.borderColor(context), borderRadius: BorderRadius.circular(99)))),
            const SizedBox(height: 18),
            Text(inProgress ? 'Interromper corrida' : 'Cancelar corrida', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 5),
            Text(inProgress ? 'Durante a viagem, o cancelamento é permitido apenas em situações de segurança ou emergência.' : 'Selecione o motivo do cancelamento.', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
            const SizedBox(height: 14),
            Flexible(child: ListView.separated(shrinkWrap: true, itemCount: items.length, separatorBuilder: (_, __) => Divider(height: 1, color: AppTheme.borderColor(context)), itemBuilder: (context, index) {
              final item = items[index];
              final code = '${item['code'] ?? ''}';
              return RadioListTile<String>(
                value: code,
                groupValue: _selectedCode,
                onChanged: (value) => setState(() => _selectedCode = value),
                contentPadding: EdgeInsets.zero,
                title: Text('${item['title'] ?? 'Motivo'}', style: const TextStyle(fontWeight: FontWeight.w500)),
                subtitle: item['description'] == null ? null : Text('${item['description']}', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
                secondary: item['safety_related'] == true ? const Icon(Icons.shield_outlined, color: Color(0xFFEF4444)) : null,
              );
            })),
            if (_selectedCode != null && (requiresDetail || _selectedCode == 'other')) ...[
              const SizedBox(height: 12),
              TextFormField(minLines: 2, maxLines: 4, onChanged: (value) => _detail = value, decoration: const InputDecoration(labelText: 'Detalhes', hintText: 'Explique o que aconteceu')),
            ],
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: AppButton(label: 'Voltar', variant: AppButtonVariant.secondary, onPressed: _submitting ? null : () => Navigator.of(context).pop(false))),
              const SizedBox(width: 10),
              Expanded(child: AppButton(label: inProgress ? 'Interromper' : 'Cancelar', icon: Icons.close_rounded, loading: _submitting, onPressed: _selectedCode == null ? null : () => _submit(requiresDetail))),
            ]),
          ]);
        },
      ),
    );
  }

  Future<void> _submit(bool requiresDetail) async {
    if (requiresDetail && _detail.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Informe os detalhes do cancelamento.')));
      return;
    }
    setState(() => _submitting = true);
    final ok = await context.read<DriverController>().cancelActiveRide(reasonCode: _selectedCode!, reasonText: _detail.trim().isEmpty ? null : _detail.trim());
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) Navigator.of(context).pop(true);
  }
}
