import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../controllers/driver_controller.dart';
import '../../controllers/driver_setup_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/driver_document_model.dart';
import '../../widgets/app_skeleton.dart';
import 'driver_vehicle_page.dart';

class DriverDocumentsPage extends StatefulWidget {
  const DriverDocumentsPage({super.key});

  @override
  State<DriverDocumentsPage> createState() => _DriverDocumentsPageState();
}

class _DriverDocumentsPageState extends State<DriverDocumentsPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DriverSetupController>().load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<DriverSetupController>();
    final driver = context.watch<DriverController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('RideX'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                backgroundColor: AppTheme.softCardColor(context),
                foregroundColor: AppTheme.textColor(context),
                shape: const StadiumBorder(),
              ),
              onPressed: () => _showHelp(context),
              icon: const Icon(Icons.help_rounded, size: 18),
              label: const Text('Ajuda'),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: setup.load,
        child: setup.loading && setup.documents.isEmpty && setup.vehicles.isEmpty
            ? const AppListSkeleton(
                itemCount: 5,
                showHeader: true,
                padding: EdgeInsets.fromLTRB(24, 18, 24, 42),
              )
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 42),
                children: [
                  Text(
                    'Documentos',
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Envie seus documentos e acompanhe a análise do cadastro.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 24),
                  _ReviewSummaryCard(setup: setup, driver: driver),
                  if (setup.error != null) ...[
                    const SizedBox(height: 14),
                    _DocumentMessage(message: setup.error!, error: true),
                  ],
                  if (setup.successMessage != null) ...[
                    const SizedBox(height: 14),
                    _DocumentMessage(message: setup.successMessage!),
                  ],
                  const SizedBox(height: 28),
                  Text(
                    'Documentos pessoais',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  _DocumentItem(
                    definition: _DocumentDefinition.cnhFront,
                    document: setup.documentFor('cnh_front'),
                  ),
                  _DocumentItem(
                    definition: _DocumentDefinition.cnhBack,
                    document: setup.documentFor('cnh_back'),
                  ),
                  _DocumentItem(
                    definition: _DocumentDefinition.profilePhoto,
                    document: setup.documentFor('profile_photo'),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Veículo',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  _VehicleRequirement(setup: setup),
                  _DocumentItem(
                    definition: _DocumentDefinition.vehicleDocument,
                    document: setup.documentFor('vehicle_document'),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Segurança e termos',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  _DocumentItem(
                    definition: _DocumentDefinition.terms,
                    document: setup.documentFor('terms'),
                  ),
                  _ReadOnlyRequirement(
                    title: 'Verificação de segurança',
                    subtitle: driver.approved
                        ? 'Concluída pelo administrador'
                        : 'Será concluída durante a análise',
                    complete: driver.approved,
                  ),
                  const SizedBox(height: 30),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(58),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: setup.saving || !setup.allRequirementsUploaded
                        ? null
                        : () => _submit(context),
                    icon: setup.saving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded),
                    label: Text(
                      driver.approved
                          ? 'Cadastro aprovado'
                          : setup.allRequirementsUploaded
                              ? 'Enviar para análise'
                              : 'Complete os itens pendentes',
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Future<void> _submit(BuildContext context) async {
    final ok = await context.read<DriverSetupController>().submitForReview();
    if (ok && context.mounted) {
      await context.read<DriverController>().loadDriverState(silent: true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cadastro enviado para análise.')),
      );
    }
  }

  void _showHelp(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 8, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Como enviar documentos',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500),
              ),
              SizedBox(height: 14),
              Text(
                'Use imagens nítidas, sem cortes e com todos os dados legíveis. São aceitos JPG, PNG, WEBP e PDF com até 10 MB.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewSummaryCard extends StatelessWidget {
  final DriverSetupController setup;
  final DriverController driver;
  const _ReviewSummaryCard({required this.setup, required this.driver});

  @override
  Widget build(BuildContext context) {
    final approved = driver.approved;
    final complete = setup.allRequirementsUploaded;
    final color = approved
        ? const Color(0xFF2A9D55)
        : complete
            ? const Color(0xFFF59E0B)
            : const Color(0xFFC84A58);
    final title = approved
        ? 'Cadastro aprovado'
        : complete
            ? 'Cadastro pronto para análise'
            : '${setup.missingCount} requisito(s) pendente(s)';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: color.withOpacity(AppTheme.isDark(context) ? .16 : .10),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: color.withOpacity(.45)),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: color.withOpacity(.16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              approved
                  ? Icons.verified_rounded
                  : complete
                      ? Icons.hourglass_top_rounded
                      : Icons.assignment_late_outlined,
              color: color,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 5),
                Text(
                  approved
                      ? 'Você já pode ficar online.'
                      : complete
                          ? 'Envie o cadastro e aguarde a aprovação.'
                          : 'Toque nos itens abaixo para enviar os arquivos.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DocumentItem extends StatelessWidget {
  final _DocumentDefinition definition;
  final DriverDocumentModel? document;
  const _DocumentItem({required this.definition, required this.document});

  @override
  Widget build(BuildContext context) {
    final state = _DocumentState.from(document);
    final controller = context.watch<DriverSetupController>();

    return InkWell(
      onTap: controller.saving ? null : () => _openActions(context),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppTheme.borderColor(context)),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: AppTheme.softCardColor(context),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(definition.icon),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    definition.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    document?.rejectionReason?.trim().isNotEmpty == true
                        ? '${state.label}: ${document!.rejectionReason}'
                        : state.label,
                    style: Theme.of(context)
                        .textTheme
                        .bodyLarge
                        ?.copyWith(color: state.color),
                  ),
                ],
              ),
            ),
            if (controller.saving)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }

  Future<void> _openActions(BuildContext context) async {
    if (definition.type == 'terms') {
      await _acceptTerms(context);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                definition.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                definition.description,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                  shape: const StadiumBorder(),
                ),
                onPressed: () async {
                  Navigator.of(sheetContext).pop();
                  final ok = await context
                      .read<DriverSetupController>()
                      .pickAndUploadDocument(definition.type);
                  if (ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Documento enviado para análise.'),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(document == null ? 'Selecionar arquivo' : 'Reenviar'),
              ),
              if (document?.hasFile == true) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () async {
                    Navigator.of(sheetContext).pop();
                    final url = await context
                        .read<DriverSetupController>()
                        .signedDocumentUrl(document!);
                    if (url != null) {
                      await launchUrl(
                        Uri.parse(url),
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: const Text('Visualizar arquivo'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _acceptTerms(BuildContext context) async {
    if (document?.approved == true) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Termos e condições'),
        content: const Text(
          'Confirmo que os dados e documentos enviados são verdadeiros e autorizo a análise do cadastro.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Aceitar'),
          ),
        ],
      ),
    );
    if (accepted == true && context.mounted) {
      await context.read<DriverSetupController>().acceptTerms();
    }
  }
}

class _VehicleRequirement extends StatelessWidget {
  final DriverSetupController setup;
  const _VehicleRequirement({required this.setup});

  @override
  Widget build(BuildContext context) {
    final vehicle = setup.primaryVehicle;
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const DriverVehiclePage()),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppTheme.borderColor(context)),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 70,
              height: 50,
              child: Image.asset(
                vehicle?.vehicleType == 'moto'
                    ? 'assets/vehicles/moto_top.png'
                    : 'assets/vehicles/car_top.png',
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    vehicle?.displayName ?? 'Adicionar veículo',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    vehicle == null
                        ? 'Obrigatório para enviar o cadastro'
                        : '${vehicle.plateLabel} · ${_statusLabel(vehicle.status)}',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }

  static String _statusLabel(String status) {
    switch (status) {
      case 'approved':
        return 'Aprovado';
      case 'rejected':
        return 'Reprovado';
      default:
        return 'Em análise';
    }
  }
}

class _ReadOnlyRequirement extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool complete;
  const _ReadOnlyRequirement({
    required this.title,
    required this.subtitle,
    required this.complete,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppTheme.borderColor(context)),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: AppTheme.softCardColor(context),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.shield_outlined),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: complete
                              ? const Color(0xFF2A9D55)
                              : AppTheme.mutedColor(context),
                        ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

class _DocumentMessage extends StatelessWidget {
  final String message;
  final bool error;
  const _DocumentMessage({required this.message, this.error = false});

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

class _DocumentDefinition {
  final String type;
  final String title;
  final String description;
  final IconData icon;
  const _DocumentDefinition({
    required this.type,
    required this.title,
    required this.description,
    required this.icon,
  });

  static const cnhFront = _DocumentDefinition(
    type: 'cnh_front',
    title: 'CNH — frente',
    description: 'Envie a parte da frente da sua CNH.',
    icon: Icons.badge_outlined,
  );
  static const cnhBack = _DocumentDefinition(
    type: 'cnh_back',
    title: 'CNH — verso',
    description: 'Envie a parte de trás da sua CNH.',
    icon: Icons.badge_rounded,
  );
  static const profilePhoto = _DocumentDefinition(
    type: 'profile_photo',
    title: 'Foto do perfil',
    description: 'Envie uma foto recente, nítida e sem acessórios no rosto.',
    icon: Icons.face_rounded,
  );
  static const vehicleDocument = _DocumentDefinition(
    type: 'vehicle_document',
    title: 'Documento do veículo',
    description: 'Envie o CRLV ou documento equivalente do veículo principal.',
    icon: Icons.description_outlined,
  );
  static const terms = _DocumentDefinition(
    type: 'terms',
    title: 'Termos e condições',
    description: 'Leia e aceite os termos para enviar seu cadastro.',
    icon: Icons.fact_check_outlined,
  );
}

class _DocumentState {
  final String label;
  final Color color;
  const _DocumentState(this.label, this.color);

  factory _DocumentState.from(DriverDocumentModel? document) {
    if (document == null) {
      return const _DocumentState('Pendente', Color(0xFFC84A58));
    }
    switch (document.status) {
      case 'approved':
        return const _DocumentState('Concluído', Color(0xFF2A9D55));
      case 'rejected':
        return const _DocumentState('Reprovado', Color(0xFFC84A58));
      default:
        return const _DocumentState('Em análise', Color(0xFFF59E0B));
    }
  }
}
