import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../models/land_coordinate.dart';
import '../../../utils/land_geometry.dart';
import '../../../widgets/land_boundary_map.dart';
import '../../../widgets/primary_button.dart';
import '../models/crop_farm_location.dart';
import '../services/crop_location_service.dart';
import '../widgets/crop_feature_card.dart';
import 'crop_recommendation_result_screen.dart';

/// Two ways to pick a farm location and land size:
///   • [_InputMode.map]    – tap corner points (e.g. 4 corners) on satellite map
///   • [_InputMode.manual] – enter city/village/district name & optional acres
enum _InputMode { map, manual }

class CropLocationScreen extends StatefulWidget {
  const CropLocationScreen({
    super.key,
    this.mapBuilder,
    this.locationService,
  });

  final BoundaryMapBuilder? mapBuilder;
  final CropLocationService? locationService;

  @override
  State<CropLocationScreen> createState() => _CropLocationScreenState();
}

class _CropLocationScreenState extends State<CropLocationScreen> {
  late final _locationService = widget.locationService ?? CropLocationService();
  final _searchController = TextEditingController();
  final _manualAreaController = TextEditingController();
  final _searchFocus = FocusNode();

  _InputMode _inputMode = _InputMode.map;

  // Map polygon boundary points (minimum 3 points; 4+ for rectangular fields)
  List<LandCoordinate> _points = const [];
  LandCoordinate? _focusTarget;
  double _focusZoom = 16;

  // Manual mode resolved location
  LandCoordinate? _manualPoint;
  String? _manualAddress;

  // Resolved center address for boundary mode
  String? _boundaryAddress;
  String? _error;
  bool _isGeocoding = false;
  bool _isLocating = false;
  int _selectionRequest = 0;

  double get _measuredAcres => LandGeometry.areaAcres(_points);
  double? get _manualAcres =>
      double.tryParse(_manualAreaController.text.trim());

  LandCoordinate? get _activeCenter {
    if (_inputMode == _InputMode.map) {
      return LandGeometry.centerOf(_points);
    }
    return _manualPoint;
  }

  String? get _activeAddress {
    if (_inputMode == _InputMode.map) {
      if (_points.length < 3) return null;
      final center = _activeCenter;
      return _boundaryAddress ??
          (center == null
              ? null
              : '${center.latitude.toStringAsFixed(4)}, ${center.longitude.toStringAsFixed(4)}');
    }
    return _manualAddress;
  }

  double? get _activeAreaAcres {
    if (_inputMode == _InputMode.map) {
      return _points.length >= 3 ? _measuredAcres : null;
    }
    final parsed = _manualAcres;
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  bool get _canContinue {
    if (_isGeocoding || _isLocating) return false;
    if (_inputMode == _InputMode.map) {
      return _points.length >= 3 && _activeCenter != null;
    }
    return _manualPoint != null && _manualAddress != null;
  }

  void _addBoundaryPoint(LandCoordinate point) {
    _searchFocus.unfocus();
    setState(() {
      _points = [..._points, point];
      _error = null;
    });
    if (_points.length >= 3) {
      _resolveBoundaryAddress();
    } else {
      setState(() => _boundaryAddress = null);
    }
  }

  void _dragBoundaryPoint(int index, LandCoordinate updated) {
    if (index < 0 || index >= _points.length) return;
    setState(() {
      final copy = List<LandCoordinate>.from(_points);
      copy[index] = updated;
      _points = copy;
    });
    if (_points.length >= 3) {
      _resolveBoundaryAddress();
    }
  }

  void _undoLastPoint() {
    if (_points.isEmpty) return;
    setState(() {
      _points = _points.sublist(0, _points.length - 1);
      _error = null;
      if (_points.length < 3) {
        _boundaryAddress = null;
      }
    });
    if (_points.length >= 3) {
      _resolveBoundaryAddress();
    }
  }

  void _clearPoints() {
    if (_points.isEmpty) return;
    setState(() {
      _points = const [];
      _boundaryAddress = null;
      _error = null;
    });
  }

  Future<void> _resolveBoundaryAddress() async {
    final center = LandGeometry.centerOf(_points);
    if (center == null) return;
    final request = ++_selectionRequest;
    setState(() => _isGeocoding = true);
    try {
      final farmLocation = await _locationService.fromCoordinates(
        latitude: center.latitude,
        longitude: center.longitude,
      );
      if (!mounted || request != _selectionRequest) return;
      setState(() => _boundaryAddress = farmLocation.address);
    } on CropLocationException {
      if (!mounted || request != _selectionRequest) return;
      // Keep coordinates fallback so offline field selection still works.
      setState(() {
        _boundaryAddress =
            '${center.latitude.toStringAsFixed(4)}, ${center.longitude.toStringAsFixed(4)}';
      });
    } finally {
      if (mounted && request == _selectionRequest) {
        setState(() => _isGeocoding = false);
      }
    }
  }

  Future<void> _useCurrentLocation() async {
    _searchFocus.unfocus();
    final request = ++_selectionRequest;
    setState(() {
      _isLocating = true;
      _error = null;
    });
    try {
      final farmLocation = await _locationService.currentLocation();
      if (!mounted || request != _selectionRequest) return;
      final point = LandCoordinate(
        latitude: farmLocation.latitude,
        longitude: farmLocation.longitude,
      );
      setState(() {
        _focusTarget = point;
        _focusZoom = 16;
        if (_inputMode == _InputMode.manual) {
          _manualPoint = point;
          _manualAddress = farmLocation.address;
          _searchController.text = farmLocation.address;
        }
      });
    } on CropLocationException catch (error) {
      if (mounted && request == _selectionRequest) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted && request == _selectionRequest) {
        setState(() => _isLocating = false);
      }
    }
  }

  Future<void> _searchAddress({bool openMapAfter = false}) async {
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      setState(
          () => _error = 'Please enter a city, village, or district name.');
      return;
    }
    _searchFocus.unfocus();
    final request = ++_selectionRequest;
    setState(() {
      _isGeocoding = true;
      _error = null;
    });
    try {
      final farmLocation = await _locationService.fromAddress(query);
      if (!mounted || request != _selectionRequest) return;
      final point = LandCoordinate(
        latitude: farmLocation.latitude,
        longitude: farmLocation.longitude,
      );
      setState(() {
        _manualPoint = point;
        _manualAddress = farmLocation.address;
        _focusTarget = point;
        _focusZoom = 14;
        if (openMapAfter) {
          _inputMode = _InputMode.map;
        }
      });
    } on CropLocationException catch (error) {
      if (mounted && request == _selectionRequest) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted && request == _selectionRequest) {
        setState(() => _isGeocoding = false);
      }
    }
  }

  void _openMapAtManualLocation() {
    if (_manualPoint != null) {
      _searchFocus.unfocus();
      setState(() {
        _focusTarget = _manualPoint;
        _focusZoom = 14;
        _inputMode = _InputMode.map;
        _error = null;
      });
    } else {
      _searchAddress(openMapAfter: true);
    }
  }

  void _continue() {
    final center = _activeCenter;
    final address = _activeAddress;
    if (center == null || address == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CropRecommendationResultScreen(
          location: CropFarmLocation(
            latitude: center.latitude,
            longitude: center.longitude,
            address: address,
            areaAcres: _activeAreaAcres,
            pointCount: _inputMode == _InputMode.map ? _points.length : 0,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    _manualAreaController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  String _formatAreaText(BuildContext context, double acres) {
    final kanals = acres * 8.0;
    if (acres < 0.125) {
      final marlas = acres * 160.0;
      return '${acres.toStringAsFixed(3)} ${context.tr('Acres')} (${marlas.toStringAsFixed(1)} ${context.tr('Marlas')})';
    }
    return '${acres.toStringAsFixed(2)} ${context.tr('Acres')} (${kanals.toStringAsFixed(1)} ${context.tr('Kanals')})';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.cream,
        appBar: AppBar(
          title: Text(context.tr('Select Farm Land')),
          actions: [
            if (_inputMode == _InputMode.map && _points.isNotEmpty) ...[
              IconButton(
                tooltip: context.tr('Undo last point'),
                onPressed: _undoLastPoint,
                icon: const Icon(Icons.undo_rounded),
              ),
              IconButton(
                tooltip: context.tr('Clear points'),
                onPressed: _clearPoints,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              _ModeTabBar(
                mode: _inputMode,
                onModeChanged: (mode) {
                  if (mode == _inputMode) return;
                  setState(() {
                    _inputMode = mode;
                    _error = null;
                  });
                  if (mode == _InputMode.manual) {
                    Future.delayed(
                      const Duration(milliseconds: 150),
                      _searchFocus.requestFocus,
                    );
                  } else {
                    _searchFocus.unfocus();
                  }
                },
              ),
              const SizedBox(height: 10),
              if (_inputMode == _InputMode.map)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Stack(
                      children: [
                        LandBoundaryMap(
                          points: _points,
                          editable: true,
                          initialMapType: MapType.satellite,
                          focusTarget: _focusTarget,
                          focusZoom: _focusZoom,
                          onTapPoint: _addBoundaryPoint,
                          onDragPoint: _dragBoundaryPoint,
                          onMyLocationPressed: _useCurrentLocation,
                          isLocating: _isLocating,
                          borderRadius: 18,
                          mapBuilder: widget.mapBuilder,
                        ),
                        // Point count & area status pill at bottom-left of map
                        Positioned(
                          left: 12,
                          bottom: 12,
                          right: 60,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.white.withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(12),
                                border:
                                    Border.all(color: AppColors.borderLight),
                              ),
                              child: Text(
                                _points.length < 3
                                    ? '${_points.length} point${_points.length == 1 ? '' : 's'} placed · Tap ${3 - _points.length} more corner${3 - _points.length == 1 ? '' : 's'} (e.g. 4 corners)'
                                    : '${_points.length} ${context.tr('points')} · ${_formatAreaText(context, _measuredAcres)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.dark,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_inputMode == _InputMode.manual)
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr('Enter your farm location'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.dark,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          context.tr(
                            'Search city, village, or district name (you can also mark 4 corners on the map afterwards)',
                          ),
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                focusNode: _searchFocus,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) => _searchAddress(),
                                decoration: InputDecoration(
                                  hintText: context.tr(
                                    'e.g. Lahore, Faisalabad, Multan…',
                                  ),
                                  prefixIcon: const Icon(
                                    Icons.search_rounded,
                                    color: AppColors.muted,
                                  ),
                                  filled: true,
                                  fillColor: AppColors.white,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 14,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(
                                      color: AppColors.borderLight,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(
                                      color: AppColors.borderLight,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(
                                      color: AppColors.primary,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            SizedBox(
                              height: 52,
                              child: ElevatedButton(
                                onPressed: _isGeocoding
                                    ? null
                                    : () => _searchAddress(),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                ),
                                child: _isGeocoding
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : Text(context.tr('Search')),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _manualAreaController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            hintText: context.tr(
                              'Land area in Acres (optional, e.g. 2.5)',
                            ),
                            prefixIcon: const Icon(
                              Icons.square_foot_rounded,
                              color: AppColors.muted,
                            ),
                            filled: true,
                            fillColor: AppColors.white,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: AppColors.borderLight,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: AppColors.borderLight,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: AppColors.primary,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                        if (_manualPoint != null) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _openMapAtManualLocation,
                            icon: const Icon(Icons.pentagon_outlined),
                            label: Text(
                              context.tr(
                                'Mark 4 Boundary Points on Satellite Map',
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primary,
                              side: const BorderSide(color: AppColors.primary),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              minimumSize: const Size(double.infinity, 44),
                            ),
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                size: 16,
                                color: Color(0xFFB3261E),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  context.tr(_error!),
                                  style: const TextStyle(
                                    color: Color(0xFFB3261E),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 18),
                        const Text(
                          'Popular farming areas',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            'Lahore',
                            'Faisalabad',
                            'Multan',
                            'Gujranwala',
                            'Sahiwal',
                            'Bahawalpur',
                            'Rahim Yar Khan',
                            'Sialkot',
                          ].map((city) {
                            return ActionChip(
                              label: Text(city),
                              onPressed: () {
                                _searchController.text = city;
                                _searchAddress();
                              },
                              backgroundColor: AppColors.white,
                              side: const BorderSide(
                                color: AppColors.borderLight,
                              ),
                              labelStyle: const TextStyle(
                                color: AppColors.dark,
                                fontSize: 12,
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CropFeatureCard(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            _canContinue
                                ? Icons.location_on_rounded
                                : Icons.crop_square_rounded,
                            color: _canContinue
                                ? AppColors.farmAccent
                                : AppColors.muted,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _inputMode == _InputMode.map &&
                                          _points.length >= 3
                                      ? '${context.tr('Selected land')} · ${_formatAreaText(context, _measuredAcres)}'
                                      : context.tr('Farm location'),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.muted,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                if (_isGeocoding || _isLocating)
                                  Text(
                                    context.tr('Finding location…'),
                                    style: TextStyle(color: AppColors.dark),
                                  )
                                else
                                  Text(
                                    _activeAddress ??
                                        (_inputMode == _InputMode.map
                                            ? context.tr(
                                                'Tap 3+ corner points (e.g. 4 corners) on the map to measure your land',
                                              )
                                            : context.tr(
                                                'Search a city or village above',
                                              )),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.dark,
                                    ),
                                  ),
                                if (_error != null &&
                                    _inputMode == _InputMode.map) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    context.tr(_error!),
                                    style: const TextStyle(
                                      color: Color(0xFFB3261E),
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    PrimaryButton(
                      label: context.tr('Analyze & Recommend Crops'),
                      icon: Icons.arrow_forward_rounded,
                      onPressed: _canContinue ? _continue : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class _ModeTabBar extends StatelessWidget {
  const _ModeTabBar({
    required this.mode,
    required this.onModeChanged,
  });

  final _InputMode mode;
  final ValueChanged<_InputMode> onModeChanged;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(18, 12, 18, 0),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight),
        ),
        child: Row(
          children: [
            _Tab(
              label: context.tr('Draw on Map'),
              icon: Icons.pentagon_outlined,
              selected: mode == _InputMode.map,
              onTap: () => onModeChanged(_InputMode.map),
            ),
            _Tab(
              label: context.tr('Enter Manually'),
              icon: Icons.edit_location_alt_rounded,
              selected: mode == _InputMode.manual,
              onTap: () => onModeChanged(_InputMode.manual),
            ),
          ],
        ),
      );
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: selected ? AppColors.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? Colors.white : AppColors.muted,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
