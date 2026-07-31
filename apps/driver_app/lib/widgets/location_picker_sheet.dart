import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../models/map_point_model.dart';
import '../services/location_service.dart';
import 'app_button.dart';
import 'app_text_field.dart';

class LocationPickerSheet extends StatefulWidget {
  final bool destination;
  final void Function(MapPoint point) onSelected;

  const LocationPickerSheet({super.key, required this.destination, required this.onSelected});

  @override
  State<LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends State<LocationPickerSheet> {
  final controller = TextEditingController();
  final service = LocationService();
  bool loading = false;
  final suggestions = const [
    'Av. Paulista, 1578',
    'Shopping Cidade São Paulo',
    'Aeroporto de Guarulhos',
    'Parque Ibirapuera',
    'Rua Augusta, 1000',
  ];

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> searchAndSelect(String value) async {
    if (value.trim().isEmpty) return;
    setState(() => loading = true);
    final point = await service.pointFromAddress(value, destination: widget.destination);
    if (!mounted) return;
    widget.onSelected(point);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 18,
          right: 18,
          top: 12,
          bottom: MediaQuery.of(context).viewInsets.bottom + 18,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(color: AppTheme.borderLight, borderRadius: BorderRadius.circular(999)),
              ),
            ),
            const SizedBox(height: 18),
            Text(widget.destination ? 'Buscar destino' : 'Definir origem', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text('Digite um endereço ou selecione uma sugestão para montar a rota.', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 16),
            AppTextField(
              controller: controller,
              label: widget.destination ? 'Destino' : 'Origem',
              hint: 'Rua, número, bairro ou ponto de referência',
              icon: widget.destination ? Icons.search_rounded : Icons.my_location_rounded,
            ),
            const SizedBox(height: 12),
            AppButton(
              label: 'Usar endereço',
              icon: Icons.arrow_forward_rounded,
              loading: loading,
              onPressed: () => searchAndSelect(controller.text),
            ),
            const SizedBox(height: 16),
            Text('Sugestões rápidas', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: suggestions.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final item = suggestions[index];
                  return InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => searchAndSelect(item),
                    child: Container(
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF181818) : const Color(0xFFF5F5F5),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF202B3F) : AppTheme.borderLight),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.place_outlined, color: AppTheme.primary, size: 20),
                          const SizedBox(width: 10),
                          Expanded(child: Text(item, style: const TextStyle(fontWeight: FontWeight.w300))),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
