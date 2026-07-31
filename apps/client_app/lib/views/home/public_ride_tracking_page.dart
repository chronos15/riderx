import 'dart:async';
import 'package:flutter/material.dart';
import 'package:uber_client_app/core/maps/app_lat_lng.dart';
import '../../core/theme/app_theme.dart';
import '../../services/safety_service.dart';
import '../../widgets/app_map_view.dart';
import '../../widgets/app_skeleton.dart';

class PublicRideTrackingPage extends StatefulWidget {
  final String token;
  const PublicRideTrackingPage({super.key, required this.token});

  @override
  State<PublicRideTrackingPage> createState() => _PublicRideTrackingPageState();
}

class _PublicRideTrackingPageState extends State<PublicRideTrackingPage> {
  final SafetyService _service = SafetyService();
  Timer? _timer;
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _load(silent: true));
  }

  Future<void> _load({bool silent = false}) async {
    try {
      final data = await _service.sharedRide(widget.token);
      if (mounted) setState(() { _data = data; _error = null; });
    } catch (e) {
      if (mounted && !silent) setState(() => _error = e.toString().replaceAll('Exception:', '').trim());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (_error != null) return Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center))));
    if (data == null) {
      return const Scaffold(
        body: AppShimmer(
          child: Stack(
            children: [
              Positioned.fill(child: SkeletonBox(height: double.infinity, radius: 0)),
              Positioned(
                left: 16,
                right: 16,
                bottom: 18,
                child: SafeArea(
                  child: SkeletonBox(height: 214, radius: 24),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final ride = Map<String, dynamic>.from((data['ride'] as Map?) ?? const {});
    final driver = Map<String, dynamic>.from((data['driver'] as Map?) ?? const {});
    final vehicle = Map<String, dynamic>.from((data['vehicle'] as Map?) ?? const {});
    final location = data['location'] is Map ? Map<String, dynamic>.from(data['location'] as Map) : null;
    final current = location == null ? null : LatLng((location['lat'] as num).toDouble(), (location['lng'] as num).toDouble());
    final destination = ride['destination_lat'] == null ? null : LatLng((ride['destination_lat'] as num).toDouble(), (ride['destination_lng'] as num).toDouble());
    final route = [if (current != null) current, if (destination != null) destination];
    return Scaffold(
      body: Stack(children: [
        Positioned.fill(child: AppMapView(currentPosition: current, destination: destination, routePoints: route, showRoute: route.length >= 2, vehicleType: '${vehicle['vehicle_type'] ?? 'car'}', label: 'Viagem compartilhada')),
        Positioned(left: 16, right: 16, bottom: 18, child: SafeArea(child: Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: AppTheme.cardColor(context), borderRadius: BorderRadius.circular(24), border: Border.all(color: AppTheme.borderColor(context))), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Icon(Icons.shield_rounded, color: Color(0xFF16A34A)), const SizedBox(width: 9), Expanded(child: Text('Acompanhamento de viagem', style: Theme.of(context).textTheme.titleLarge))]),
          const SizedBox(height: 12),
          Text('${driver['name'] ?? 'Motorista'} • ${vehicle['brand'] ?? ''} ${vehicle['model'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w500)),
          Text('${vehicle['color'] ?? ''} • ${vehicle['plate'] ?? ''}', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
          const SizedBox(height: 12),
          Text('Destino', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
          Text('${ride['destination_address'] ?? '-'}', maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          Text('Status: ${_status('${ride['status'] ?? ''}')}', style: const TextStyle(fontWeight: FontWeight.w500)),
        ])))),
      ]),
    );
  }

  static String _status(String value) {
    switch (value) {
      case 'driver_arriving': return 'motorista a caminho';
      case 'driver_arrived': return 'motorista no local';
      case 'in_progress': return 'viagem em andamento';
      case 'completed': return 'viagem finalizada';
      case 'cancelled': return 'viagem cancelada';
      default: return value;
    }
  }
}
