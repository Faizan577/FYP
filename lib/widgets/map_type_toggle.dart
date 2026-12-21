import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/localization/app_localizations.dart';
import '../core/theme/app_theme.dart';

/// Toggle pill allowing users to switch between Satellite and Normal map views.
class MapTypeToggle extends StatelessWidget {
  const MapTypeToggle({
    super.key,
    required this.mapType,
    required this.onChanged,
  });

  final MapType mapType;
  final ValueChanged<MapType> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.white.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderLight),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MapTypeChip(
              label: context.tr('Satellite'),
              icon: Icons.satellite_alt_rounded,
              selected: mapType == MapType.satellite,
              onTap: () => onChanged(MapType.satellite),
            ),
            const SizedBox(width: 2),
            _MapTypeChip(
              label: context.tr('Normal'),
              icon: Icons.map_outlined,
              selected: mapType == MapType.normal,
              onTap: () => onChanged(MapType.normal),
            ),
          ],
        ),
      );
}

class _MapTypeChip extends StatelessWidget {
  const _MapTypeChip({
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
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected ? Colors.white : AppColors.dark,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : AppColors.dark,
                ),
              ),
            ],
          ),
        ),
      );
}
