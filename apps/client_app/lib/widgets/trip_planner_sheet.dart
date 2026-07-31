import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../controllers/map_controller.dart';
import '../core/theme/app_theme.dart';
import '../models/map_point_model.dart';
import '../models/saved_passenger_model.dart';
import '../services/location_service.dart';
import '../services/ride_service.dart';

class TripPlannerSheet extends StatefulWidget {
  final TextEditingController pickupController;
  final TextEditingController destinationController;
  final bool initialDestinationFocus;
  final ValueChanged<MapPoint> onPickupSelected;
  final ValueChanged<MapPoint> onDestinationSelected;
  final VoidCallback onPickPickupOnMap;
  final VoidCallback onPickDestinationOnMap;
  final Future<void> Function()? onDone;
  final MapPoint? searchCenter;
  final DateTime? scheduledFor;
  final ValueChanged<DateTime?>? onScheduledForChanged;
  final SavedPassengerModel? selectedPassenger;
  final ValueChanged<SavedPassengerModel?>? onPassengerChanged;

  const TripPlannerSheet({
    super.key,
    required this.pickupController,
    required this.destinationController,
    this.initialDestinationFocus = true,
    required this.onPickupSelected,
    required this.onDestinationSelected,
    required this.onPickPickupOnMap,
    required this.onPickDestinationOnMap,
    this.onDone,
    this.searchCenter,
    this.scheduledFor,
    this.onScheduledForChanged,
    this.selectedPassenger,
    this.onPassengerChanged,
  });

  @override
  State<TripPlannerSheet> createState() => _TripPlannerSheetState();
}

class _TripPlannerSheetState extends State<TripPlannerSheet> {
  static const _minimumSearchCharacters = 3;
  static const _searchDebounce = Duration(milliseconds: 300);
  static const _cacheLifetime = Duration(minutes: 2);

  final _service = LocationService();
  final _rideService = RideService();
  final _pickupFocus = FocusNode();
  final _destinationFocus = FocusNode();
  final _localPickupController = TextEditingController();
  final _localDestinationController = TextEditingController();

  Timer? _debounce;
  Timer? _initialFocusTimer;
  List<LocationSuggestion> _suggestions = const [];
  final Map<String, _SuggestionCacheEntry> _suggestionCache = {};
  bool _loading = false;
  bool _finishing = false;
  bool _locatingCurrent = false;
  bool _pickupActive = false;
  bool _hasSearched = false;
  bool _updatingControllers = false;
  int _searchGeneration = 0;
  String? _lastScheduledQuery;
  String? _lastCompletedQuery;
  MapPoint? _searchAnchor;
  String _placesSessionToken = LocationService.newPlacesSessionToken();
  DateTime? _scheduledFor;
  SavedPassengerModel? _selectedPassenger;

  @override
  void initState() {
    super.initState();
    _localPickupController.text = widget.pickupController.text;
    _localDestinationController.text = widget.destinationController.text;
    _pickupActive = !widget.initialDestinationFocus;
    _scheduledFor = widget.scheduledFor;
    _selectedPassenger = widget.selectedPassenger;
    _searchAnchor = widget.searchCenter;
    if (_searchAnchor == null) {
      _service.lastKnownSearchCenter().then((point) {
        if (mounted && _searchAnchor == null) _searchAnchor = point;
      });
    }
    _localPickupController.addListener(_onTextChanged);
    _localDestinationController.addListener(_onTextChanged);
    _pickupFocus.addListener(() {
      if (_pickupFocus.hasFocus) {
        _cancelPendingSearch();
        if (!_pickupActive) setState(() => _pickupActive = true);
        _queueSearch(_searchDebounce);
      }
    });
    _destinationFocus.addListener(() {
      if (_destinationFocus.hasFocus) {
        _cancelPendingSearch();
        if (_pickupActive) setState(() => _pickupActive = false);
        _queueSearch(_searchDebounce);
      }
    });
    _initialFocusTimer = Timer(const Duration(milliseconds: 320), () {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (_pickupFocus.hasFocus || _destinationFocus.hasFocus) return;
      _requestFieldFocus(
        widget.initialDestinationFocus ? _destinationFocus : _pickupFocus,
      );
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _initialFocusTimer?.cancel();
    _pickupFocus.dispose();
    _destinationFocus.dispose();
    _localPickupController.dispose();
    _localDestinationController.dispose();
    super.dispose();
  }

  TextEditingController get _activeController => _pickupActive ? _localPickupController : _localDestinationController;
  bool get _canContinue => _localPickupController.text.trim().isNotEmpty && _localDestinationController.text.trim().isNotEmpty;

  void _onTextChanged() {
    if (_updatingControllers) return;
    _cancelPendingSearch();
    _queueSearch(_searchDebounce);
  }

  void _cancelPendingSearch() {
    _debounce?.cancel();
    _searchGeneration++;
  }

  void _queueSearch(Duration delay) {
    _debounce?.cancel();
    final normalized = _normalizedQuery(_activeController.text);
    if (normalized.length < _minimumSearchCharacters) {
      _lastScheduledQuery = null;
      _clearShortQueryState();
      return;
    }
    final searchKey = '${_pickupActive ? 'pickup' : 'destination'}|$normalized';
    if (searchKey == _lastScheduledQuery && _loading) return;
    if (searchKey == _lastCompletedQuery && !_loading && _hasSearched) return;
    _lastScheduledQuery = searchKey;
    _debounce = Timer(delay, _searchNow);
  }

  Future<void> _searchNow() async {
    final query = _activeController.text.trim();
    final normalizedQuery = _normalizedQuery(query);
    final pickupSearch = _pickupActive;
    final searchKey = '${pickupSearch ? 'pickup' : 'destination'}|$normalizedQuery';
    final generation = ++_searchGeneration;
    if (normalizedQuery.length < _minimumSearchCharacters) {
      _clearShortQueryState();
      return;
    }

    final now = DateTime.now();
    _suggestionCache.removeWhere(
      (_, entry) => now.difference(entry.createdAt) > _cacheLifetime,
    );
    final cacheKey = _cacheKey(normalizedQuery, pickupSearch);
    final cached = _suggestionCache[cacheKey];
    if (cached != null &&
        now.difference(cached.createdAt) <= _cacheLifetime) {
      if (!mounted) return;
      _lastCompletedQuery = searchKey;
      setState(() {
        _suggestions = cached.values;
        _loading = false;
        _hasSearched = true;
      });
      return;
    }

    setState(() {
      _loading = true;
    });
    final result = await _service.searchPlaces(
      query,
      near: _searchAnchor,
      sessionToken: _placesSessionToken,
    );
    if (!mounted ||
        generation != _searchGeneration ||
        pickupSearch != _pickupActive ||
        normalizedQuery != _normalizedQuery(_activeController.text)) {
      return;
    }
    final limited = List<LocationSuggestion>.unmodifiable(result.take(8));
    _suggestionCache[cacheKey] = _SuggestionCacheEntry(
      createdAt: DateTime.now(),
      values: limited,
    );
    _lastCompletedQuery = searchKey;
    setState(() {
      _suggestions = limited;
      _loading = false;
      _hasSearched = true;
    });
  }

  String _normalizedQuery(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  String _cacheKey(String query, bool pickupSearch) {
    final anchor = _searchAnchor;
    final anchorKey = anchor == null
        ? 'none'
        : '${anchor.lat.toStringAsFixed(3)},${anchor.lng.toStringAsFixed(3)}';
    return '${pickupSearch ? 'pickup' : 'destination'}|$anchorKey|$query';
  }

  void _clearShortQueryState() {
    if (!mounted) return;
    if (!_loading && !_hasSearched && _suggestions.isEmpty) return;
    setState(() {
      _loading = false;
      _hasSearched = false;
      _suggestions = const [];
    });
  }

  void _requestFieldFocus(FocusNode focusNode) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (focusNode.hasFocus) return;
    FocusScope.of(context).requestFocus(focusNode);
  }

  Future<void> _selectSuggestion(LocationSuggestion suggestion) async {
    _cancelPendingSearch();
    setState(() => _loading = true);
    final point = await _service.pointFromSuggestion(
      suggestion,
      destination: !_pickupActive,
      sessionToken: _placesSessionToken,
    );
    if (!mounted) return;
    _placesSessionToken = LocationService.newPlacesSessionToken();

    if (_pickupActive) {
      _searchAnchor = point;
      _updatingControllers = true;
      _localPickupController.text = point.address;
      widget.pickupController.text = point.address;
      _updatingControllers = false;
      widget.onPickupSelected(point);
      _pickupActive = false;
      _requestFieldFocus(_destinationFocus);
    } else {
      _updatingControllers = true;
      _localDestinationController.text = point.address;
      widget.destinationController.text = point.address;
      _updatingControllers = false;
      widget.onDestinationSelected(point);
      if (_localPickupController.text.trim().isEmpty) {
        _pickupActive = true;
        _requestFieldFocus(_pickupFocus);
      }
    }

    setState(() {
      _loading = false;
      _hasSearched = false;
      _suggestions = const [];
    });
    if (_canContinue && !_pickupActive) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }

  Future<void> _useCurrentLocation({bool? asPickup}) async {
    if (_locatingCurrent) return;
    final useAsPickup = asPickup ?? _pickupActive;
    FocusScope.of(context).unfocus();
    setState(() => _locatingCurrent = true);
    try {
      final point = await _service.currentPosition(
        addressLabel: useAsPickup
            ? 'Minha localização atual'
            : 'Destino na localização atual',
      );
      if (!mounted) return;
      _cancelPendingSearch();
      _updatingControllers = true;
      if (useAsPickup) {
        _searchAnchor = point;
        _localPickupController.text = point.address;
        widget.pickupController.text = point.address;
        widget.onPickupSelected(point);
        _pickupActive = false;
      } else {
        _localDestinationController.text = point.address;
        widget.destinationController.text = point.address;
        widget.onDestinationSelected(point);
      }
      _updatingControllers = false;
      _suggestions = const [];
      _hasSearched = false;
      if (useAsPickup) {
        _requestFieldFocus(_destinationFocus);
      } else if (_localPickupController.text.trim().isEmpty) {
        _pickupActive = true;
        _requestFieldFocus(_pickupFocus);
      }
    } on LocationAccessException catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(exception.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Não foi possível obter sua localização agora.'),
          ),
        );
    } finally {
      if (mounted) setState(() => _locatingCurrent = false);
    }
  }

  String get _scheduleLabel {
    final value = _scheduledFor;
    if (value == null) return 'Ir agora';
    final now = DateTime.now();
    final sameDay = value.year == now.year &&
        value.month == now.month &&
        value.day == now.day;
    if (sameDay) return 'Hoje, ${DateFormat('HH:mm').format(value)}';
    return DateFormat('dd/MM, HH:mm').format(value);
  }

  String get _passengerLabel =>
      _selectedPassenger?.name.trim().isNotEmpty == true
          ? _selectedPassenger!.name.trim()
          : 'Para mim';

  Future<void> _openSchedulePicker() async {
    FocusScope.of(context).unfocus();
    final selection = await showModalBottomSheet<_ScheduleSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _SchedulePickerSheet(initial: _scheduledFor),
    );
    if (!mounted || selection == null || selection.value == _scheduledFor) return;
    setState(() => _scheduledFor = selection.value);
    widget.onScheduledForChanged?.call(selection.value);
  }

  Future<void> _openPassengerPicker({bool startAdding = false}) async {
    FocusScope.of(context).unfocus();

    if (startAdding) {
      final values = await _showAddPassengerPage(context);
      if (!mounted || values == null) return;
      try {
        final saved = await _rideService.savePassenger(
          name: values['name']!,
          phone: values['phone']!,
        );
        if (!mounted) return;
        setState(() => _selectedPassenger = saved);
        widget.onPassengerChanged?.call(saved);
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                error.toString().replaceAll('Exception:', '').trim(),
              ),
            ),
          );
      }
      return;
    }

    final selection = await showModalBottomSheet<_PassengerSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _PassengerPickerSheet(
        service: _rideService,
        selected: _selectedPassenger,
      ),
    );
    if (!mounted || selection == null) return;
    setState(() => _selectedPassenger = selection.value);
    widget.onPassengerChanged?.call(selection.value);
  }

  Future<void> _finish() async {
    if (_finishing || !_canContinue) return;
    FocusScope.of(context).unfocus();
    widget.pickupController.text = _localPickupController.text.trim();
    widget.destinationController.text = _localDestinationController.text.trim();
    setState(() => _finishing = true);
    try {
      await widget.onDone?.call();
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  void _pickOnMap() {
    Navigator.of(context).pop(false);
    if (_pickupActive) {
      widget.onPickPickupOnMap();
    } else {
      widget.onPickDestinationOnMap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? const Color(0xFF111111) : Colors.white,
      child: SafeArea(
        child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      icon: Icon(Icons.arrow_back_rounded, color: AppTheme.textColor(context), size: 27),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Planeje sua viagem',
                        style: TextStyle(
                          color: AppTheme.textColor(context),
                          fontSize: 21,
                          height: 1.05,
                          fontWeight: FontWeight.w500,
                          letterSpacing: -.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 14),
                child: Row(
                  children: [
                    Flexible(
                      child: _PlannerChip(
                        icon: Icons.schedule_rounded,
                        label: _scheduleLabel,
                        selected: true,
                        onTap: _openSchedulePicker,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: _PlannerChip(
                        icon: Icons.person_rounded,
                        label: _passengerLabel,
                        selected: true,
                        onTap: _openPassengerPicker,
                      ),
                    ),
                    const SizedBox(width: 10),
                    _CircleButton(
                      icon: Icons.person_add_alt_1_rounded,
                      onTap: () => _openPassengerPicker(startAdding: true),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: _RouteInputBox(
                  pickupController: _localPickupController,
                  destinationController: _localDestinationController,
                  pickupFocus: _pickupFocus,
                  destinationFocus: _destinationFocus,
                  pickupActive: _pickupActive,
                  onClearPickup: () {
                    _localPickupController.clear();
                    _requestFieldFocus(_pickupFocus);
                  },
                  onClearDestination: () {
                    _localDestinationController.clear();
                    _requestFieldFocus(_destinationFocus);
                  },
                  onUseCurrentPickupLocation: () =>
                      _useCurrentLocation(asPickup: true),
                  onUseCurrentDestinationLocation: () =>
                      _useCurrentLocation(asPickup: false),
                  locatingCurrent: _locatingCurrent,
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: _locatingCurrent ? null : () => _useCurrentLocation(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1F1F1F)
                          : const Color(0xFFF5F6F8),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        if (_locatingCurrent)
                          const SizedBox.square(
                            dimension: 19,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          Icon(
                            Icons.my_location_rounded,
                            color: AppTheme.textColor(context),
                            size: 19,
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _locatingCurrent
                                ? 'Obtendo sua localização...'
                                : _pickupActive
                                    ? 'Usar minha localização como partida'
                                    : 'Usar minha localização como destino',
                            style: TextStyle(
                              color: AppTheme.textColor(context),
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: AppTheme.mutedColor(context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: _pickOnMap,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1F1F1F) : const Color(0xFFF5F6F8),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.location_searching_rounded, color: AppTheme.textColor(context), size: 19),
                        const SizedBox(width: 12),
                        Expanded(child: Text(_pickupActive ? 'Definir partida pelo mapa' : 'Definir destino pelo mapa', style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w400))),
                        Icon(Icons.chevron_right_rounded, color: AppTheme.mutedColor(context)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(child: _buildSearchContent(context)),
              _KeyboardAwarePlannerFooter(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 16),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF111111) : Colors.white,
                    border: Border(top: BorderSide(color: AppTheme.borderColor(context))),
                  ),
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _localPickupController,
                    builder: (context, _, __) =>
                        ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _localDestinationController,
                      builder: (context, _, __) => SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: ElevatedButton(
                          onPressed:
                              _canContinue && !_finishing ? _finish : null,
                          style: ElevatedButton.styleFrom(
                            elevation: 0,
                            backgroundColor: _canContinue
                                ? (isDark
                                    ? Colors.white
                                    : const Color(0xFF111111))
                                : (isDark
                                    ? const Color(0xFF2A2A2A)
                                    : const Color(0xFFE6E6E6)),
                            foregroundColor: _canContinue
                                ? (isDark ? Colors.black : Colors.white)
                                : AppTheme.mutedColor(context),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            child: _finishing
                                ? Row(
                                    key: const ValueKey('route-loading'),
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SizedBox.square(
                                        dimension: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                          color: isDark
                                              ? Colors.black
                                              : Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      const Text(
                                        'Confirmando...',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ],
                                  )
                                : const Text(
                                    'Confirmar rota',
                                    key: ValueKey('route-idle'),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w500,
                                      fontSize: 16,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
    );
  }

  Widget _buildSearchContent(BuildContext context) {
    final query = _activeController.text.trim();
    if (!_loading && _hasSearched && _suggestions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 20, 32, 46),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: AppTheme.softCardColor(context),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.search_off_rounded, color: AppTheme.mutedColor(context), size: 28),
              ),
              const SizedBox(height: 14),
              Text(
                'Sem locais encontrados...',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textColor(context), fontSize: 17, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 6),
              Text(
                'Confira a rua e o número ou tente incluir o bairro e a cidade.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.mutedColor(context), fontSize: 14, height: 1.35, fontWeight: FontWeight.w300),
              ),
            ],
          ),
        ),
      );
    }

    if (!_loading &&
        !_hasSearched &&
        _suggestions.isEmpty &&
        query.length < _minimumSearchCharacters) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(34, 18, 34, 48),
          child: Text(
            'Digite ao menos 3 caracteres para buscar rua, número, bairro ou estabelecimento.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.mutedColor(context), height: 1.4, fontWeight: FontWeight.w300),
          ),
        ),
      );
    }

    final hasMapboxResults =
        _suggestions.any((item) => item.provider == 'mapbox');
    final itemCount = _suggestions.length + (hasMapboxResults ? 1 : 0);
    return Stack(
      children: [
        ListView.separated(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          itemCount: itemCount,
          separatorBuilder: (_, __) => Divider(
            height: 1,
            color: AppTheme.borderColor(context),
          ),
          itemBuilder: (context, index) {
            if (index == _suggestions.length) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(54, 12, 4, 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'powered by Mapbox',
                    style: TextStyle(
                      color: AppTheme.mutedColor(context),
                      fontSize: 11,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
                ),
              );
            }
            final item = _suggestions[index];
            return _SuggestionTile(
              suggestion: item,
              onTap: () => _selectSuggestion(item),
            );
          },
        ),
        if (_loading)
          const Positioned(
            top: 10,
            right: 24,
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      ],
    );
  }
}

class _SuggestionCacheEntry {
  final DateTime createdAt;
  final List<LocationSuggestion> values;

  const _SuggestionCacheEntry({
    required this.createdAt,
    required this.values,
  });
}

class _KeyboardAwarePlannerFooter extends StatelessWidget {
  final Widget child;

  const _KeyboardAwarePlannerFooter({required this.child});

  @override
  Widget build(BuildContext context) {
    final keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardBottom),
      child: child,
    );
  }
}

class _PlannerChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _PlannerChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF242424) : const Color(0xFFF1F2F4),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AppTheme.textColor(context), size: 17),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.textColor(context),
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              color: AppTheme.textColor(context),
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _CircleButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(color: isDark ? const Color(0xFF242424) : const Color(0xFFF1F2F4), shape: BoxShape.circle),
        child: Icon(icon, color: AppTheme.textColor(context)),
      ),
    );
  }
}

class _RouteInputBox extends StatelessWidget {
  final TextEditingController pickupController;
  final TextEditingController destinationController;
  final FocusNode pickupFocus;
  final FocusNode destinationFocus;
  final bool pickupActive;
  final VoidCallback onClearPickup;
  final VoidCallback onClearDestination;
  final VoidCallback onUseCurrentPickupLocation;
  final VoidCallback onUseCurrentDestinationLocation;
  final bool locatingCurrent;

  const _RouteInputBox({
    required this.pickupController,
    required this.destinationController,
    required this.pickupFocus,
    required this.destinationFocus,
    required this.pickupActive,
    required this.onClearPickup,
    required this.onClearDestination,
    required this.onUseCurrentPickupLocation,
    required this.onUseCurrentDestinationLocation,
    required this.locatingCurrent,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = pickupActive || destinationFocus.hasFocus ? Colors.white.withOpacity(isDark ? .92 : 1) : AppTheme.borderColor(context);
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF151515) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border, width: 1.6),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(17, 18, 8, 0),
            child: Column(
              children: [
                Container(width: 12, height: 12, decoration: BoxDecoration(color: isDark ? Colors.white70 : Colors.black87, shape: BoxShape.circle)),
                Container(width: 3, height: 31, margin: const EdgeInsets.symmetric(vertical: 2), color: isDark ? Colors.white38 : Colors.black26),
                Container(width: 12, height: 12, decoration: BoxDecoration(color: isDark ? Colors.white70 : Colors.black87, borderRadius: BorderRadius.circular(2))),
              ],
            ),
          ),
          Expanded(
            child: Column(
              children: [
                _PlannerTextField(
                  controller: pickupController,
                  focusNode: pickupFocus,
                  hint: 'Local de partida',
                  onClear: onClearPickup,
                  quickActionIcon: Icons.my_location_rounded,
                  quickActionLoading: locatingCurrent,
                  onQuickAction: onUseCurrentPickupLocation,
                ),
                Divider(height: 1, color: AppTheme.borderColor(context)),
                _PlannerTextField(
                  controller: destinationController,
                  focusNode: destinationFocus,
                  hint: 'Para onde?',
                  onClear: onClearDestination,
                  quickActionIcon: Icons.my_location_rounded,
                  quickActionLoading: locatingCurrent,
                  onQuickAction: onUseCurrentDestinationLocation,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlannerTextField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final VoidCallback onClear;
  final IconData? quickActionIcon;
  final VoidCallback? onQuickAction;
  final bool quickActionLoading;
  const _PlannerTextField({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.onClear,
    this.quickActionIcon,
    this.onQuickAction,
    this.quickActionLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.search,
        style: TextStyle(
          color: AppTheme.textColor(context),
          fontWeight: FontWeight.w400,
          fontSize: 16,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            color: AppTheme.mutedColor(context),
            fontWeight: FontWeight.w300,
            fontSize: 16,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: const EdgeInsets.only(top: 14, right: 4),
          suffixIcon: _PlannerFieldActions(
            controller: controller,
            onClear: onClear,
            quickActionIcon: quickActionIcon,
            onQuickAction: onQuickAction,
            quickActionLoading: quickActionLoading,
          ),
        ),
      ),
    );
  }
}

class _PlannerFieldActions extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onClear;
  final IconData? quickActionIcon;
  final VoidCallback? onQuickAction;
  final bool quickActionLoading;

  const _PlannerFieldActions({
    required this.controller,
    required this.onClear,
    required this.quickActionIcon,
    required this.onQuickAction,
    required this.quickActionLoading,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (quickActionIcon != null)
          IconButton(
            tooltip: 'Usar localização atual',
            onPressed: quickActionLoading ? null : onQuickAction,
            icon: quickActionLoading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    quickActionIcon,
                    color: AppTheme.textColor(context),
                    size: 20,
                  ),
          ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) => AnimatedSwitcher(
            duration: const Duration(milliseconds: 120),
            child: value.text.trim().isEmpty
                ? const SizedBox.shrink(key: ValueKey('clear-hidden'))
                : IconButton(
                    key: const ValueKey('clear-visible'),
                    onPressed: onClear,
                    icon: Icon(
                      Icons.cancel_rounded,
                      color: AppTheme.mutedColor(context),
                      size: 20,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  final LocationSuggestion suggestion;
  final VoidCallback onTap;
  const _SuggestionTile({
    required this.suggestion,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = suggestion.title.isNotEmpty ? suggestion.title : suggestion.address;
    final subtitle = suggestion.subtitle.isNotEmpty &&
            suggestion.subtitle.trim() != title.trim()
        ? suggestion.subtitle.trim()
        : '';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 4),
        child: Row(
          children: [
            SizedBox(
              width: 54,
              child: Column(
                children: [
                  Icon(
                    Icons.location_on_outlined,
                    color: isDark ? Colors.white70 : Colors.black87,
                    size: 23,
                  ),
                  if (suggestion.lat != null && suggestion.lng != null)
                    Text(_distanceHint(suggestion), style: TextStyle(color: AppTheme.mutedColor(context), fontSize: 11, fontWeight: FontWeight.w300)),
                ],
              ),
            ),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: title,
                      style: TextStyle(
                        color: AppTheme.textColor(context),
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      TextSpan(
                        text: '  $subtitle',
                        style: TextStyle(
                          color: AppTheme.mutedColor(context),
                          fontSize: 14,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _distanceHint(LocationSuggestion suggestion) {
    final distance = suggestion.distanceKm;
    if (distance != null) {
      if (distance < 1) return '${(distance * 1000).round()} m';
      return '${distance.toStringAsFixed(distance < 10 ? 1 : 0)} km';
    }
    return 'mapa';
  }
}

class _ScheduleSelection {
  final DateTime? value;
  const _ScheduleSelection(this.value);
}

class _SchedulePickerSheet extends StatefulWidget {
  final DateTime? initial;
  const _SchedulePickerSheet({this.initial});

  @override
  State<_SchedulePickerSheet> createState() => _SchedulePickerSheetState();
}

class _SchedulePickerSheetState extends State<_SchedulePickerSheet> {
  late DateTime _selected;
  String? _error;

  @override
  void initState() {
    super.initState();
    final minimum = DateTime.now().add(const Duration(minutes: 20));
    _selected = widget.initial != null && widget.initial!.isAfter(minimum)
        ? widget.initial!
        : minimum.add(const Duration(minutes: 10));
  }

  Future<void> _chooseDate() async {
    final now = DateTime.now();
    final value = await showDatePicker(
      context: context,
      initialDate: _selected,
      firstDate: now,
      lastDate: now.add(const Duration(days: 90)),
    );
    if (value == null || !mounted) return;
    setState(() {
      _selected = DateTime(
        value.year,
        value.month,
        value.day,
        _selected.hour,
        _selected.minute,
      );
      _error = null;
    });
  }

  Future<void> _chooseTime() async {
    final value = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selected),
    );
    if (value == null || !mounted) return;
    setState(() {
      _selected = DateTime(
        _selected.year,
        _selected.month,
        _selected.day,
        value.hour,
        value.minute,
      );
      _error = null;
    });
  }

  void _confirm() {
    final minimum = DateTime.now().add(const Duration(minutes: 20));
    if (_selected.isBefore(minimum)) {
      setState(() {
        _error = 'Escolha um horário com pelo menos 20 minutos de antecedência.';
      });
      return;
    }
    Navigator.of(context).pop(_ScheduleSelection(_selected));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: AppTheme.borderColor(context),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Quando será a viagem?',
            style: TextStyle(
              color: AppTheme.textColor(context),
              fontSize: 21,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Você receberá uma confirmação 15 minutos antes. A busca começa automaticamente no horário escolhido.',
            style: TextStyle(
              color: AppTheme.mutedColor(context),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 18),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(Icons.bolt_rounded),
            title: const Text('Ir agora'),
            subtitle: const Text('Iniciar a busca assim que confirmar'),
            onTap: () => Navigator.of(context).pop(
              const _ScheduleSelection(null),
            ),
          ),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _ScheduleValueButton(
                  icon: Icons.calendar_month_rounded,
                  label: DateFormat('dd/MM').format(_selected),
                  onTap: _chooseDate,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ScheduleValueButton(
                  icon: Icons.schedule_rounded,
                  label: DateFormat('HH:mm').format(_selected),
                  onTap: _chooseTime,
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          const SizedBox(height: 18),
          SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: _confirm,
              style: FilledButton.styleFrom(
                backgroundColor: isDark ? Colors.white : Colors.black,
                foregroundColor: isDark ? Colors.black : Colors.white,
              ),
              child: const Text(
                'Agendar viagem',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleValueButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ScheduleValueButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 19),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        foregroundColor: AppTheme.textColor(context),
        side: BorderSide(color: AppTheme.borderColor(context)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

class _PassengerSelection {
  final SavedPassengerModel? value;
  const _PassengerSelection(this.value);
}

Future<Map<String, String>?> _showAddPassengerPage(
  BuildContext context,
) {
  return Navigator.of(context, rootNavigator: true).push<Map<String, String>>(
    PageRouteBuilder<Map<String, String>>(
      opaque: true,
      fullscreenDialog: true,
      transitionDuration: const Duration(milliseconds: 240),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (context, animation, secondaryAnimation) =>
          const _AddPassengerPage(),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, .025),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

class _AddPassengerPage extends StatefulWidget {
  const _AddPassengerPage();

  @override
  State<_AddPassengerPage> createState() => _AddPassengerPageState();
}

class _AddPassengerPageState extends State<_AddPassengerPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _nameFocus = FocusNode();
  final _phoneFocus = FocusNode();
  Timer? _focusTimer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    // Aguarda a rota opaca terminar de entrar antes de abrir o IME.
    _focusTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted || _closing || _nameFocus.hasFocus) return;
      _nameFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _nameFocus.dispose();
    _phoneFocus.dispose();
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _focusTimer?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop();
  }

  void _submit() {
    if (_closing || _formKey.currentState?.validate() != true) return;
    _closing = true;
    _focusTimer?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop({
      'name': _nameController.text.trim(),
      'phone': _phoneController.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: AppTheme.cardColor(context),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 18, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Voltar',
                    onPressed: _close,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Adicionar passageiro',
                      style: TextStyle(
                        color: AppTheme.textColor(context),
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: AppTheme.borderColor(context)),
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _nameController,
                        focusNode: _nameFocus,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        onFieldSubmitted: (_) => _phoneFocus.requestFocus(),
                        decoration: const InputDecoration(
                          labelText: 'Nome do passageiro',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                        validator: (value) =>
                            (value?.trim().length ?? 0) < 2
                                ? 'Informe o nome.'
                                : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _phoneController,
                        focusNode: _phoneFocus,
                        keyboardType: TextInputType.phone,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'Telefone',
                          hintText: '(00) 00000-0000',
                          prefixIcon: Icon(Icons.phone_outlined),
                        ),
                        validator: (value) {
                          final digits = '${value ?? ''}'
                              .replaceAll(RegExp(r'\D'), '');
                          return digits.length < 10 || digits.length > 15
                              ? 'Informe um telefone válido.'
                              : null;
                        },
                      ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: _submit,
                        child: const Text('Salvar passageiro'),
                      ),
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

class _PassengerPickerSheet extends StatefulWidget {
  final RideService service;
  final SavedPassengerModel? selected;
  const _PassengerPickerSheet({
    required this.service,
    this.selected,
  });

  @override
  State<_PassengerPickerSheet> createState() => _PassengerPickerSheetState();
}

class _PassengerPickerSheetState extends State<_PassengerPickerSheet> {
  List<SavedPassengerModel> _items = const [];
  bool _loading = true;
  bool _adding = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await widget.service.savedPassengers();
      if (mounted) setState(() => _items = items);
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceAll('Exception:', '').trim());
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    if (_adding || !mounted) return;
    setState(() {
      _adding = true;
      _error = null;
    });

    final values = await _showAddPassengerPage(context);

    if (!mounted) return;
    if (values == null) {
      setState(() => _adding = false);
      return;
    }

    try {
      final saved = await widget.service.savePassenger(
        name: values['name']!,
        phone: values['phone']!,
      );
      if (!mounted) return;
      Navigator.of(context).pop(_PassengerSelection(saved));
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceAll('Exception:', '').trim());
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _delete(SavedPassengerModel item) async {
    try {
      await widget.service.deletePassenger(item.id);
      if (!mounted) return;
      setState(() => _items = _items.where((value) => value.id != item.id).toList());
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceAll('Exception:', '').trim());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .72,
      minChildSize: .45,
      maxChildSize: .92,
      builder: (context, controller) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Para quem é a viagem?',
                    style: TextStyle(
                      color: AppTheme.textColor(context),
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Adicionar passageiro',
                  onPressed: _adding ? null : _add,
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    controller: controller,
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    children: [
                      ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.person_rounded),
                        ),
                        title: const Text('Para mim'),
                        subtitle: const Text('Usar os dados da minha conta'),
                        trailing: widget.selected == null
                            ? const Icon(Icons.check_circle_rounded)
                            : null,
                        onTap: () => Navigator.of(context).pop(
                          const _PassengerSelection(null),
                        ),
                      ),
                      const Divider(height: 1),
                      for (final item in _items)
                        ListTile(
                          leading: const CircleAvatar(
                            child: Icon(Icons.person_outline_rounded),
                          ),
                          title: Text(item.name),
                          subtitle: Text(item.phone),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.selected?.id == item.id)
                                const Icon(Icons.check_circle_rounded),
                              IconButton(
                                tooltip: 'Excluir',
                                onPressed: () => _delete(item),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ],
                          ),
                          onTap: () => Navigator.of(context).pop(
                            _PassengerSelection(item),
                          ),
                        ),
                      if (_items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 28, 18, 8),
                          child: Text(
                            'Adicione nome e telefone de quem costuma viajar com você. Esses dados ficam disponíveis apenas na sua conta.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppTheme.mutedColor(context),
                              height: 1.4,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
