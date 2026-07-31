import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../controllers/map_controller.dart';
import '../../controllers/ride_controller.dart';
import '../../core/maps/app_lat_lng.dart';
import '../../core/theme/app_theme.dart';
import '../../models/map_point_model.dart';
import '../../services/location_service.dart';
import '../../services/ride_service.dart';
import '../../services/stripe_payment_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';


List<LatLng> _routeGeometryPoints(Map<String, dynamic> change) {
  final raw = change['route_geometry'];
  if (raw is! List) return const <LatLng>[];
  final points = <LatLng>[];
  for (final coordinate in raw) {
    if (coordinate is! List || coordinate.length < 2) continue;
    final lng = coordinate[0] is num
        ? (coordinate[0] as num).toDouble()
        : double.tryParse('${coordinate[0]}');
    final lat = coordinate[1] is num
        ? (coordinate[1] as num).toDouble()
        : double.tryParse('${coordinate[1]}');
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      continue;
    }
    points.add(LatLng(lat, lng));
  }
  return points;
}

Future<void> _syncSearchingRequestMap(
  BuildContext context,
  Map<String, dynamic> change,
) async {
  final ride = context.read<RideController>();
  final request = ride.currentRequest;
  if (request == null ||
      ride.currentRide != null ||
      !const {'awaiting_payment', 'searching'}.contains(request.status)) {
    return;
  }
  final pickupLat = request.pickupLat;
  final pickupLng = request.pickupLng;
  final destinationLat = request.destinationLat;
  final destinationLng = request.destinationLng;
  if (pickupLat == null ||
      pickupLng == null ||
      destinationLat == null ||
      destinationLng == null) {
    return;
  }
  await context.read<MapController>().syncActiveRequestRoute(
        requestId: request.id,
        routeRevision: request.routeRevision,
        pickupAddress: request.pickupAddress ?? 'Origem da viagem',
        pickupLat: pickupLat,
        pickupLng: pickupLng,
        destinationAddress:
            request.destinationAddress ?? 'Destino da viagem',
        destinationLat: destinationLat,
        destinationLng: destinationLng,
        distanceKm: request.estimatedDistanceKm?.toDouble(),
        durationMin: request.estimatedDurationMin,
        routePoints: _routeGeometryPoints(change),
        force: true,
      );
}

class RideRouteChangePage extends StatefulWidget {
  final String changeType;
  const RideRouteChangePage({super.key, required this.changeType})
      : assert(changeType == 'pickup' || changeType == 'destination');

  @override
  State<RideRouteChangePage> createState() => _RideRouteChangePageState();
}

class _RideRouteChangePageState extends State<RideRouteChangePage> {
  final _location = LocationService();
  final _service = RideService();
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  String _session = LocationService.newPlacesSessionToken();
  List<LocationSuggestion> _suggestions = const [];
  MapPoint? _selected;
  bool _searching = false;
  bool _locating = false;
  bool _submitting = false;
  String? _error;

  bool get isPickup => widget.changeType == 'pickup';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _search(String value) {
    _selected = null;
    _debounce?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      setState(() => _suggestions = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 320), () async {
      if (!mounted) return;
      setState(() => _searching = true);
      try {
        final ride = context.read<RideController>();
        final request = ride.currentRequest;
        final current = ride.currentRide;
        final near = MapPoint(
          label: 'Corrida atual',
          address: isPickup
              ? request?.pickupAddress ?? current?.pickupAddress ?? ''
              : request?.destinationAddress ?? current?.destinationAddress ?? '',
          lat: isPickup
              ? request?.pickupLat ?? current?.pickupLat ?? LocationService.fallbackPickup.lat
              : request?.destinationLat ?? current?.destinationLat ?? LocationService.fallbackDestination.lat,
          lng: isPickup
              ? request?.pickupLng ?? current?.pickupLng ?? LocationService.fallbackPickup.lng
              : request?.destinationLng ?? current?.destinationLng ?? LocationService.fallbackDestination.lng,
        );
        final items = await _location.searchPlaces(
          query,
          near: near,
          sessionToken: _session,
        );
        if (mounted && _controller.text.trim() == query) {
          setState(() => _suggestions = items);
        }
      } catch (_) {
        if (mounted) setState(() => _suggestions = const []);
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  Future<void> _choose(LocationSuggestion suggestion) async {
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final point = await _location.pointFromSuggestion(
        suggestion,
        destination: !isPickup,
        sessionToken: _session,
      );
      if (!mounted) return;
      setState(() {
        _selected = point;
        _controller.text = point.address;
        _suggestions = const [];
        _session = LocationService.newPlacesSessionToken();
      });
      _focus.unfocus();
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceAll('Exception:', '').trim());
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _useCurrentLocation() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final point = await _location.currentPosition(
        addressLabel: isPickup ? 'Minha localização atual' : 'Destino na localização atual',
      );
      if (!mounted) return;
      setState(() {
        _selected = point;
        _controller.text = point.address;
        _suggestions = const [];
      });
      _focus.unfocus();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _submit() async {
    final point = _selected;
    if (point == null || _submitting) {
      setState(() => _error = 'Selecione um endereço válido na lista.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await _service.updateRideRoute(
        changeType: widget.changeType,
        pickupAddress: isPickup ? point.address : null,
        pickupLat: isPickup ? point.lat : null,
        pickupLng: isPickup ? point.lng : null,
        destinationAddress: !isPickup ? point.address : null,
        destinationLat: !isPickup ? point.lat : null,
        destinationLng: !isPickup ? point.lng : null,
      );
      if (!mounted) return;
      final oldPrice = num.tryParse('${result['old_price'] ?? 0}')?.toDouble() ?? 0;
      final newPrice = num.tryParse('${result['new_price'] ?? 0}')?.toDouble() ?? 0;
      final delta = num.tryParse('${result['price_delta'] ?? 0}')?.toDouble() ?? 0;
      final change = result['route_change'] is Map
          ? Map<String, dynamic>.from(result['route_change'] as Map)
          : <String, dynamic>{};
      if (result['requires_payment'] == true) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Confirmar nova rota'),
            content: Text(
              'A corrida passa de ${_money(oldPrice)} para ${_money(newPrice)}. '
              'Para aplicar a mudança, será necessário pagar mais ${_money(delta)}.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Agora não'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Continuar'),
              ),
            ],
          ),
        );
        if (confirmed != true) {
          try {
            await _service.cancelRideRouteChange('${change['id'] ?? ''}');
          } catch (_) {}
          return;
        }
        if (!mounted) return;
        final applied = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => RouteAdjustmentPaymentPage(
              routeChangeId: '${change['id'] ?? ''}',
            ),
          ),
        );
        if (applied == true && mounted) {
          // A tela de pagamento já atualiza o controller com a geometria e as
          // coordenadas aplicadas. Aqui apenas encerra o editor.
          Navigator.of(context).pop(true);
        }
        return;
      }

      final controller = context.read<RideController>();
      await controller.applyRouteMutationChange(change);
      if (mounted) await _syncSearchingRequestMap(context, change);
      if (!mounted) return;
      final refund = num.tryParse('${result['refund_amount'] ?? 0}')?.toDouble() ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            refund > 0
                ? 'Rota alterada. Estorno parcial de ${_money(refund)} solicitado à Stripe.'
                : 'Rota e valor atualizados com sucesso.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceAll('Exception:', '').trim());
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ride = context.watch<RideController>();
    final request = ride.currentRequest;
    final current = ride.currentRide;
    final currentAddress = isPickup
        ? request?.pickupAddress ?? current?.pickupAddress ?? '-'
        : request?.destinationAddress ?? current?.destinationAddress ?? '-';
    return Scaffold(
      appBar: AppBar(
        title: Text(isPickup ? 'Alterar local de partida' : 'Alterar destino'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isPickup ? 'Partida atual' : 'Destino atual',
                    style: TextStyle(color: AppTheme.mutedColor(context), fontSize: 12),
                  ),
                  const SizedBox(height: 5),
                  Text(currentAddress, style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              focusNode: _focus,
              onChanged: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: isPickup ? 'Nova partida' : 'Novo destino',
                hintText: 'Digite rua, número ou local',
                prefixIcon: Icon(isPickup ? Icons.trip_origin_rounded : Icons.location_on_rounded),
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _locating ? null : _useCurrentLocation,
              icon: _locating
                  ? const SizedBox.square(dimension: 17, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.my_location_rounded),
              label: Text(isPickup ? 'Usar minha localização atual' : 'Usar localização atual como destino'),
            ),
            if (_suggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var index = 0; index < _suggestions.length; index++) ...[
                      ListTile(
                        leading: const Icon(Icons.place_outlined),
                        title: Text(_suggestions[index].title),
                        subtitle: _suggestions[index].subtitle.isEmpty
                            ? null
                            : Text(_suggestions[index].subtitle),
                        onTap: () => _choose(_suggestions[index]),
                      ),
                      if (index != _suggestions.length - 1) const Divider(height: 1),
                    ],
                  ],
                ),
              ),
            ],
            if (_selected != null) ...[
              const SizedBox(height: 14),
              AppCard(
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_rounded, color: Colors.green),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_selected!.address)),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 22),
            AppButton(
              label: 'Recalcular e confirmar',
              icon: Icons.route_rounded,
              loading: _submitting,
              onPressed: _selected == null ? null : _submit,
            ),
            const SizedBox(height: 10),
            Text(
              isPickup
                  ? 'A partida só pode ser alterada antes do embarque. O motorista será avisado e a navegação será recalculada.'
                  : 'O valor pode aumentar ou diminuir. Pagamentos online recebem cobrança complementar ou estorno parcial antes da rota ser aplicada.',
              style: TextStyle(color: AppTheme.mutedColor(context), height: 1.35),
            ),
          ],
        ),
      ),
    );
  }
}

class RouteAdjustmentPaymentPage extends StatefulWidget {
  final String routeChangeId;
  const RouteAdjustmentPaymentPage({super.key, required this.routeChangeId});

  @override
  State<RouteAdjustmentPaymentPage> createState() => _RouteAdjustmentPaymentPageState();
}

class _RouteAdjustmentPaymentPageState extends State<RouteAdjustmentPaymentPage> {
  final _service = RideService();
  Map<String, dynamic>? _data;
  Timer? _timer;
  bool _loading = true;
  bool _paying = false;
  bool _allowPop = false;
  String? _error;

  Map<String, dynamic> get change => _data?['route_change'] is Map
      ? Map<String, dynamic>.from(_data!['route_change'] as Map)
      : <String, dynamic>{};
  Map<String, dynamic> get transaction => _data?['transaction'] is Map
      ? Map<String, dynamic>.from(_data!['transaction'] as Map)
      : <String, dynamic>{};

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _sync());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final data = await _service.rideRouteChange(widget.routeChangeId);
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
      });
      if ('${change['status']}' == 'applied') {
        _timer?.cancel();
        final controller = context.read<RideController>();
        await controller.applyRouteMutationChange(change);
        if (mounted) await _syncSearchingRequestMap(context, change);
        if (mounted) {
          _allowPop = true;
          Navigator.of(context).pop(true);
        }
      }
    } catch (error) {
      if (mounted && !silent) setState(() => _error = error.toString());
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  Future<void> _sync() async {
    if (_paying || !mounted) return;
    final providerId = '${transaction['provider_payment_id'] ?? ''}';
    if (providerId.isNotEmpty) {
      try {
        await _service.syncOnlinePayment(
          routeChangeId: widget.routeChangeId,
          method: '${change['payment_method'] ?? 'card'}',
        );
      } catch (_) {}
    }
    await _load(silent: true);
  }

  Future<void> _pay() async {
    if (_paying) return;
    setState(() {
      _paying = true;
      _error = null;
    });
    try {
      final method = '${change['payment_method'] ?? 'card'}'.toLowerCase();
      if (method == 'pix') {
        await _service.createPixPayment(routeChangeId: widget.routeChangeId);
        await _load(silent: true);
      } else {
        final result = await _service.createStripePaymentSheet(
          routeChangeId: widget.routeChangeId,
        );
        if (result['already_paid'] == true) {
          await _load(silent: true);
          return;
        }
        final completed = await StripePaymentService.instance.presentPaymentSheet(
          publishableKey: '${result['publishable_key'] ?? ''}',
          paymentIntentClientSecret: '${result['payment_intent_client_secret'] ?? ''}',
          merchantDisplayName: '${result['merchant_display_name'] ?? 'Rider X'}',
          merchantCountryCode: '${result['merchant_country_code'] ?? 'BR'}',
          environment: '${result['environment'] ?? 'test'}',
          darkMode: Theme.of(context).brightness == Brightness.dark,
          appleMerchantId: '${result['apple_merchant_id'] ?? ''}',
          customerEmail: '${result['customer_email'] ?? ''}',
          customerId: '${result['customer_id'] ?? ''}',
          customerEphemeralKeySecret: '${result['customer_ephemeral_key_secret'] ?? ''}',
        );
        if (completed) {
          await _service.syncOnlinePayment(
            routeChangeId: widget.routeChangeId,
            method: 'card',
          );
          await _load(silent: true);
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceAll('Exception:', '').trim());
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Future<void> _cancelAdjustment() async {
    if (_paying) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancelar alteração?'),
        content: const Text(
          'A rota atual continuará sem mudanças. Uma cobrança ainda não confirmada será cancelada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Cancelar alteração'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _paying = true);
    try {
      await _service.cancelRideRouteChange(widget.routeChangeId);
      if (mounted) {
        _allowPop = true;
        Navigator.of(context).pop(false);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final amount = num.tryParse('${change['additional_charge_amount'] ?? 0}')?.toDouble() ?? 0;
    final method = '${change['payment_method'] ?? 'card'}'.toLowerCase();
    final pixCode = '${transaction['pix_qr_code'] ?? ''}';
    final pixImage = '${transaction['pix_qr_code_base64'] ?? ''}';
    return WillPopScope(
      onWillPop: () async {
        if (_allowPop) return true;
        await _cancelAdjustment();
        return false;
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Diferença da nova rota')),
        body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                AppCard(
                  child: Column(
                    children: [
                      const Icon(Icons.route_rounded, size: 42),
                      const SizedBox(height: 12),
                      const Text('Cobrança complementar'),
                      const SizedBox(height: 4),
                      Text(_money(amount), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      Text(
                        'A nova rota só será enviada ao motorista depois da confirmação.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.mutedColor(context)),
                      ),
                    ],
                  ),
                ),
                if (method == 'pix' && pixImage.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Center(
                    child: pixImage.startsWith('http')
                        ? Image.network(pixImage, width: 220, height: 220)
                        : Image.memory(
                            base64Decode(pixImage.contains(',')
                                ? pixImage.split(',').last
                                : pixImage),
                            width: 220,
                            height: 220,
                            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                          ),
                  ),
                ],
                if (method == 'pix' && pixCode.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('PIX copia e cola', style: TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        SelectableText(pixCode, maxLines: 5),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: pixCode));
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Código PIX copiado.')),
                              );
                            }
                          },
                          icon: const Icon(Icons.copy_rounded),
                          label: const Text('Copiar código'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                ],
                const SizedBox(height: 20),
                AppButton(
                  label: method == 'pix' && pixCode.isNotEmpty
                      ? 'Já paguei, verificar'
                      : method == 'pix'
                          ? 'Gerar PIX'
                          : 'Pagar diferença',
                  icon: method == 'pix' ? Icons.pix_rounded : Icons.credit_card_rounded,
                  loading: _paying,
                  onPressed: method == 'pix' && pixCode.isNotEmpty ? _sync : _pay,
                ),
                const SizedBox(height: 10),
                AppButton(
                  label: 'Manter rota atual',
                  icon: Icons.close_rounded,
                  variant: AppButtonVariant.secondary,
                  loading: _paying,
                  onPressed: _cancelAdjustment,
                ),
              ],
            ),
      ),
    );
  }
}

String _money(double value) =>
    'R\$ ${value.toStringAsFixed(2).replaceAll('.', ',')}';
