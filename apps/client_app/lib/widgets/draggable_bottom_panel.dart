import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import '../core/theme/app_theme.dart';

class DraggableBottomPanel extends StatefulWidget {
  final double initialChildSize;
  final double minChildSize;
  final double maxChildSize;
  final Widget Function(ScrollController scrollController) builder;
  final ValueChanged<double>? onSizeChanged;

  const DraggableBottomPanel({
    super.key,
    required this.initialChildSize,
    required this.minChildSize,
    required this.maxChildSize,
    required this.builder,
    this.onSizeChanged,
  });

  @override
  State<DraggableBottomPanel> createState() => _DraggableBottomPanelState();
}

class _DraggableBottomPanelState extends State<DraggableBottomPanel> {
  late double _size;
  late final ScrollController _scrollController;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _size = widget.initialChildSize
        .clamp(widget.minChildSize, widget.maxChildSize);
    _scrollController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSizeChanged?.call(_size);
    });
  }

  @override
  void didUpdateWidget(covariant DraggableBottomPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSnap = oldWidget.initialChildSize.clamp(oldWidget.minChildSize, oldWidget.maxChildSize);
    final newSnap = widget.initialChildSize.clamp(widget.minChildSize, widget.maxChildSize);
    final nearPreviousInitial = (_size - oldSnap).abs() < .035;
    if (nearPreviousInitial && (oldSnap - newSnap).abs() > .01) {
      _size = newSnap;
    }
    _size = _size.clamp(widget.minChildSize, widget.maxChildSize);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSizeChanged?.call(_size);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _applyDrag(double deltaDy, double viewportHeight) {
    if (viewportHeight <= 0) return;
    final next = (_size - (deltaDy / viewportHeight)).clamp(widget.minChildSize, widget.maxChildSize);
    if (next != _size) {
      setState(() => _size = next);
      widget.onSizeChanged?.call(next);
    }
  }

  void _snap([double velocity = 0]) {
    final snaps = <double>{
      widget.minChildSize,
      widget.initialChildSize.clamp(widget.minChildSize, widget.maxChildSize),
      widget.maxChildSize,
    }.toList()
      ..sort();

    double target;
    if (velocity > 640) {
      target = snaps.lastWhere((item) => item < _size, orElse: () => widget.minChildSize);
    } else if (velocity < -640) {
      target = snaps.firstWhere((item) => item > _size, orElse: () => widget.maxChildSize);
    } else {
      target = snaps.reduce((a, b) => (_size - a).abs() < (_size - b).abs() ? a : b);
    }

    final resolved =
        target.clamp(widget.minChildSize, widget.maxChildSize);
    setState(() {
      _dragging = false;
      _size = resolved;
    });
    widget.onSizeChanged?.call(resolved);
  }

  void _toggle() {
    final middle = widget.initialChildSize
        .clamp(widget.minChildSize, widget.maxChildSize);
    final next =
        _size <= widget.minChildSize + .04 ? middle : widget.minChildSize;
    setState(() => _size = next);
    widget.onSizeChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final panelHeight = math.max(96.0, constraints.maxHeight * _size);

        return Align(
          alignment: Alignment.bottomCenter,
          child: AnimatedContainer(
            duration: _dragging ? Duration.zero : const Duration(milliseconds: 190),
            curve: Curves.easeOutCubic,
            width: double.infinity,
            height: panelHeight,
            // O PointerInterceptor cobre toda a área do painel no Flutter Web,
            // impedindo que o PlatformView do mapa receba drag/touch por baixo.
            child: PointerInterceptor(
              intercepting: true,
              child: Material(
                color: AppTheme.cardColor(context),
                elevation: 0,
                shadowColor: Colors.transparent,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(26),
                    topRight: Radius.circular(26),
                  ),
                  side: BorderSide(color: AppTheme.borderColor(context)),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppTheme.cardColor(context),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(26),
                      topRight: Radius.circular(26),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(isDark ? .30 : .09),
                        blurRadius: 26,
                        offset: const Offset(0, -8),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    top: false,
                    bottom: true,
                    child: Column(
                      children: [
                        _DragHeader(
                          collapsed: _size <= widget.minChildSize + .04,
                          onTap: _toggle,
                          onDragStart: () => setState(() => _dragging = true),
                          onDragUpdate: (deltaDy) => _applyDrag(deltaDy, constraints.maxHeight),
                          onDragEnd: _snap,
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                            child: widget.builder(_scrollController),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DragHeader extends StatelessWidget {
  final bool collapsed;
  final VoidCallback onTap;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final ValueChanged<double> onDragEnd;

  const _DragHeader({
    required this.collapsed,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      button: true,
      label: collapsed ? 'Expandir painel' : 'Recolher painel para ver o mapa',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTap: onTap,
        onVerticalDragStart: (_) => onDragStart(),
        onVerticalDragUpdate: (details) => onDragUpdate(details.delta.dy),
        onVerticalDragEnd: (details) => onDragEnd(details.primaryVelocity ?? 0),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF5B6A80) : const Color(0xFFD2DBEA),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 7),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    collapsed ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: AppTheme.mutedColor(context),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    collapsed ? 'Puxar para abrir' : 'Arraste pela alça para ver o mapa',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w300, color: AppTheme.mutedColor(context)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
