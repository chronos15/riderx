import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/driver_setup_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/vehicle_model.dart';
import '../../widgets/app_skeleton.dart';

class DriverVehiclePage extends StatefulWidget {
  const DriverVehiclePage({super.key});

  @override
  State<DriverVehiclePage> createState() => _DriverVehiclePageState();
}

class _DriverVehiclePageState extends State<DriverVehiclePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DriverSetupController>().load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverSetupController>();

    return Scaffold(
      appBar: AppBar(title: const Text('Veículos')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: controller.saving
            ? null
            : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const DriverVehicleEditorPage(),
                  ),
                ),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Adicionar'),
      ),
      body: RefreshIndicator(
        onRefresh: controller.load,
        child: controller.loading && controller.vehicles.isEmpty
            ? const AppListSkeleton(
                itemCount: 4,
                showHeader: true,
                padding: EdgeInsets.fromLTRB(24, 16, 24, 110),
              )
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 110),
                children: [
                  Text(
                    'Seus veículos',
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Cadastre, edite e escolha o veículo principal usado nas viagens.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  if (controller.error != null) ...[
                    const SizedBox(height: 18),
                    _MessageBox(message: controller.error!, error: true),
                  ],
                  if (controller.successMessage != null) ...[
                    const SizedBox(height: 18),
                    _MessageBox(message: controller.successMessage!),
                  ],
                  const SizedBox(height: 26),
                  if (controller.vehicles.isEmpty)
                    _EmptyVehicles(
                      onAdd: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const DriverVehicleEditorPage(),
                        ),
                      ),
                    )
                  else
                    ...controller.vehicles.map(
                      (vehicle) => Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _VehicleCard(vehicle: vehicle),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _VehicleCard extends StatelessWidget {
  final VehicleModel vehicle;
  const _VehicleCard({required this.vehicle});

  @override
  Widget build(BuildContext context) {
    final controller = context.read<DriverSetupController>();
    final status = _VehicleStatus.from(vehicle.status);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: vehicle.isPrimary
              ? AppTheme.primary
              : AppTheme.borderColor(context),
          width: vehicle.isPrimary ? 1.5 : 1,
        ),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _VehicleVisual(vehicle: vehicle),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            vehicle.displayName,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        if (vehicle.isPrimary)
                          const _SmallBadge(
                            label: 'Principal',
                            color: AppTheme.primary,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${vehicle.plateLabel} · ${vehicle.year ?? 'Ano não informado'}',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${vehicle.vehicleType == 'moto' ? 'Moto' : 'Carro'} · ${vehicle.category ?? 'Categoria padrão'} · ${vehicle.color ?? 'Cor não informada'}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 10),
                    _SmallBadge(label: status.label, color: status.color),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              if (!vehicle.isPrimary)
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => controller.setPrimary(vehicle),
                    child: const Text('Tornar principal'),
                  ),
                ),
              if (!vehicle.isPrimary) const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DriverVehicleEditorPage(vehicle: vehicle),
                    ),
                  ),
                  icon: const Icon(Icons.edit_rounded),
                  label: const Text('Editar'),
                ),
              ),
              const SizedBox(width: 10),
              IconButton.filledTonal(
                tooltip: 'Excluir veículo',
                onPressed: () => _confirmDelete(context, vehicle),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    VehicleModel vehicle,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir veículo?'),
        content: Text(
          'O veículo ${vehicle.displayName} será removido. Esta ação não pode ser desfeita.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await context.read<DriverSetupController>().deleteVehicle(vehicle);
    }
  }
}

class _VehicleVisual extends StatelessWidget {
  final VehicleModel vehicle;
  const _VehicleVisual({required this.vehicle});

  @override
  Widget build(BuildContext context) {
    final asset = vehicle.vehicleType == 'moto'
        ? 'assets/vehicles/moto_top.png'
        : 'assets/vehicles/car_top.png';
    if (vehicle.photoUrl == null) {
      return Container(
        width: 92,
        height: 74,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: AppTheme.softCardColor(context),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Image.asset(asset, fit: BoxFit.contain),
      );
    }

    return FutureBuilder<String?>(
      future: context
          .read<DriverSetupController>()
          .signedVehiclePhotoUrl(vehicle),
      builder: (context, snapshot) {
        final url = snapshot.data;
        return Container(
          width: 92,
          height: 74,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppTheme.softCardColor(context),
            borderRadius: BorderRadius.circular(16),
          ),
          child: url == null
              ? Image.asset(asset, fit: BoxFit.contain)
              : Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      Image.asset(asset, fit: BoxFit.contain),
                ),
        );
      },
    );
  }
}

class DriverVehicleEditorPage extends StatefulWidget {
  final VehicleModel? vehicle;
  const DriverVehicleEditorPage({super.key, this.vehicle});

  @override
  State<DriverVehicleEditorPage> createState() =>
      _DriverVehicleEditorPageState();
}

class _DriverVehicleEditorPageState extends State<DriverVehicleEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _brand;
  late final TextEditingController _model;
  late final TextEditingController _year;
  late final TextEditingController _color;
  late final TextEditingController _plate;
  late final TextEditingController _notes;
  late String _vehicleType;
  late String _category;
  late bool _isPrimary;
  Uint8List? _photoBytes;
  String? _photoFilename;

  @override
  void initState() {
    super.initState();
    final item = widget.vehicle;
    _brand = TextEditingController(text: item?.brand ?? '');
    _model = TextEditingController(text: item?.model ?? '');
    _year = TextEditingController(text: item?.year?.toString() ?? '');
    _color = TextEditingController(text: item?.color ?? '');
    _plate = TextEditingController(text: item?.plate ?? '');
    _notes = TextEditingController(text: item?.notes ?? '');
    _vehicleType = _normalizeVehicleType(item?.vehicleType);
    _category = _normalizeCategory(item?.category, _vehicleType);
    _isPrimary = item?.isPrimary ?? false;
  }

  static String _normalizeVehicleType(String? rawValue) {
    final value = rawValue?.trim().toLowerCase();
    return switch (value) {
      'moto' || 'motorcycle' || 'bike' => 'moto',
      _ => 'car',
    };
  }

  static String _normalizeCategory(String? rawValue, String vehicleType) {
    if (vehicleType == 'moto') return 'moto';

    final value = rawValue
        ?.trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ');

    return switch (value) {
      'comfort' || 'x comfort' || 'uber comfort' => 'comfort',
      'premium' || 'black' || 'premium / black' || 'premium black' ||
      'x premium' || 'uber black' => 'premium',
      'xl' || 'x xl' || 'uber xl' => 'xl',
      'standard' || 'x' || 'uberx' || 'uber x' || 'x compact' ||
      'compact' || 'x / standard' || 'x standard' => 'standard',
      _ => 'standard',
    };
  }

  List<(String, String)> get _availableCategories => _vehicleType == 'moto'
      ? const [('moto', 'Moto')]
      : const [
          ('standard', 'X Compact / Standard'),
          ('comfort', 'Comfort'),
          ('premium', 'Premium / Black'),
          ('xl', 'XL'),
        ];

  String get _safeCategoryValue {
    final normalized = _normalizeCategory(_category, _vehicleType);
    final validValues = _availableCategories.map((item) => item.$1).toSet();
    return validValues.contains(normalized)
        ? normalized
        : _availableCategories.first.$1;
  }

  @override
  void dispose() {
    _brand.dispose();
    _model.dispose();
    _year.dispose();
    _color.dispose();
    _plate.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverSetupController>();
    final editing = widget.vehicle != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? 'Editar veículo' : 'Adicionar veículo'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 42),
          children: [
            Text(
              editing ? 'Atualize os dados' : 'Dados do veículo',
              style: Theme.of(context).textTheme.displaySmall,
            ),
            const SizedBox(height: 10),
            Text(
              'As alterações ficam pendentes até a análise administrativa.',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 26),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'car',
                  icon: Icon(Icons.directions_car_rounded),
                  label: Text('Carro'),
                ),
                ButtonSegment(
                  value: 'moto',
                  icon: Icon(Icons.two_wheeler_rounded),
                  label: Text('Moto'),
                ),
              ],
              selected: {_vehicleType},
              onSelectionChanged: (value) => setState(() {
                _vehicleType = value.first;
                _category = _normalizeCategory(_category, _vehicleType);
              }),
            ),
            const SizedBox(height: 22),
            _PhotoPicker(
              bytes: _photoBytes,
              vehicleType: _vehicleType,
              onPick: _pickPhoto,
            ),
            const SizedBox(height: 22),
            TextFormField(
              controller: _brand,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Marca'),
              validator: _required,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _model,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Modelo'),
              validator: _required,
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _year,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Ano'),
                    validator: (value) {
                      final year = int.tryParse(value ?? '');
                      if (year == null || year < 1990 || year > 2027) {
                        return 'Ano inválido';
                      }
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _color,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Cor'),
                    validator: _required,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _plate,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Placa'),
              validator: (value) {
                final clean = (value ?? '')
                    .replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
                return clean.length == 7 ? null : 'Informe uma placa válida';
              },
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              key: ValueKey('vehicle-category-$_vehicleType'),
              value: _safeCategoryValue,
              decoration: const InputDecoration(labelText: 'Categoria'),
              items: _availableCategories
                  .map(
                    (item) => DropdownMenuItem<String>(
                      value: item.$1,
                      child: Text(item.$2),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (value) {
                if (value == null) return;
                setState(() => _category = value);
              },
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _notes,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Observações (opcional)',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Veículo principal'),
              subtitle: const Text('Usar este veículo ao receber corridas'),
              value: _isPrimary,
              onChanged: (value) => setState(() => _isPrimary = value),
            ),
            if (controller.error != null) ...[
              const SizedBox(height: 12),
              _MessageBox(message: controller.error!, error: true),
            ],
            const SizedBox(height: 22),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                shape: const StadiumBorder(),
              ),
              onPressed: controller.saving ? null : _save,
              icon: controller.saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded),
              label: Text(controller.saving ? 'Salvando…' : 'Salvar veículo'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickPhoto() async {
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      withData: true,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    if (file.bytes == null) return;
    setState(() {
      _photoBytes = file.bytes;
      _photoFilename = file.name;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final ok = await context.read<DriverSetupController>().saveVehicle(
          id: widget.vehicle?.id,
          vehicleType: _vehicleType,
          brand: _brand.text,
          model: _model.text,
          year: int.parse(_year.text),
          color: _color.text,
          plate: _plate.text,
          category: _safeCategoryValue,
          isPrimary: _isPrimary,
          notes: _notes.text,
          photoBytes: _photoBytes,
          photoFilename: _photoFilename,
        );
    if (ok && mounted) Navigator.of(context).pop();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Campo obrigatório' : null;
}

class _PhotoPicker extends StatelessWidget {
  final Uint8List? bytes;
  final String vehicleType;
  final VoidCallback onPick;
  const _PhotoPicker({
    required this.bytes,
    required this.vehicleType,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final asset = vehicleType == 'moto'
        ? 'assets/vehicles/moto_top.png'
        : 'assets/vehicles/car_top.png';
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onPick,
      child: Container(
        height: 170,
        decoration: BoxDecoration(
          color: AppTheme.softCardColor(context),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.borderColor(context)),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: const EdgeInsets.all(22),
              child: bytes == null
                  ? Image.asset(asset, fit: BoxFit.contain)
                  : Image.memory(bytes!, fit: BoxFit.contain),
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppTheme.cardColor(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.camera_alt_outlined, size: 18),
                      SizedBox(width: 6),
                      Text('Adicionar foto'),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyVehicles extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptyVehicles({required this.onAdd});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(26),
        decoration: BoxDecoration(
          color: AppTheme.cardColor(context),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: AppTheme.borderColor(context)),
        ),
        child: Column(
          children: [
            const Icon(Icons.directions_car_outlined, size: 64),
            const SizedBox(height: 18),
            Text(
              'Nenhum veículo cadastrado',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              'Adicione o veículo que será usado para realizar as viagens.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Adicionar veículo'),
            ),
          ],
        ),
      );
}

class _MessageBox extends StatelessWidget {
  final String message;
  final bool error;
  const _MessageBox({required this.message, this.error = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: error
              ? (AppTheme.isDark(context)
                  ? const Color(0xFF2B1718)
                  : const Color(0xFFFFEEEE))
              : (AppTheme.isDark(context)
                  ? const Color(0xFF142219)
                  : const Color(0xFFECF8EF)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(
              error
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              color: error
                  ? const Color(0xFFC84A58)
                  : const Color(0xFF2A9D55),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
      );
}

class _SmallBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _SmallBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withOpacity(.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
}

class _VehicleStatus {
  final String label;
  final Color color;
  const _VehicleStatus(this.label, this.color);

  factory _VehicleStatus.from(String status) {
    switch (status) {
      case 'approved':
        return const _VehicleStatus('Aprovado', Color(0xFF2A9D55));
      case 'rejected':
        return const _VehicleStatus('Reprovado', Color(0xFFC84A58));
      default:
        return const _VehicleStatus('Em análise', Color(0xFFF59E0B));
    }
  }
}
