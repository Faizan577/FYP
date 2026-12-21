import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/primary_button.dart';
import '../models/land_area_unit.dart';
import '../models/land_location.dart';
import '../models/tree_recommendation.dart';
import '../widgets/tree_screen_scaffold.dart';

class PlantationPlanScreen extends StatefulWidget {
  const PlantationPlanScreen({
    super.key,
    required this.recommendation,
    required this.location,
    required this.soilPH,
    required this.irrigationAvailable,
  });

  final TreeRecommendation recommendation;
  final LandLocation location;
  final double? soilPH;
  final bool irrigationAvailable;

  @override
  State<PlantationPlanScreen> createState() => _PlantationPlanScreenState();
}

class _PlantationPlanScreenState extends State<PlantationPlanScreen> {
  final _formKey = GlobalKey<FormState>();
  final _areaController = TextEditingController();
  LandAreaUnit _areaUnit = LandAreaUnit.acres;
  int? _treeCount;
  double? _convertedAreaSquareMeters;

  @override
  void dispose() {
    _areaController.dispose();
    super.dispose();
  }

  void _calculate() {
    if (!_formKey.currentState!.validate()) return;
    final area = double.parse(_areaController.text.trim());
    final areaSquareMeters = _areaUnit.toSquareMeters(area);
    final spacing = widget.recommendation.tree.spacingMeters;
    setState(() {
      _convertedAreaSquareMeters = areaSquareMeters;
      _treeCount = (areaSquareMeters / (spacing * spacing)).floor();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tree = widget.recommendation.tree;
    return TreeScreenScaffold(
      title: 'Plantation plan',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          Text(context.tr('Plan your tree layout'),
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: AppColors.dark)),
          const SizedBox(height: 8),
          Text(
              context
                  .tr('Estimate planting capacity for {location}.')
                  .replaceAll('{location}', widget.location.name),
              style: const TextStyle(color: AppColors.muted, height: 1.4)),
          const SizedBox(height: 20),
          TreeInfoCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.tr('Recommended tree'),
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.muted)),
                const SizedBox(height: 5),
                Text(tree.name,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.dark)),
                Text(tree.scientificName,
                    style: const TextStyle(
                        fontStyle: FontStyle.italic, color: AppColors.muted)),
                const SizedBox(height: 14),
                Text(
                    context
                        .tr('Spacing: {spacing}')
                        .replaceAll('{spacing}', tree.spacingDisplay),
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, color: AppColors.dark)),
                Text(
                    context
                        .tr('Calculation uses {spacing} m average spacing.')
                        .replaceAll(
                            '{spacing}', tree.spacingMeters.toStringAsFixed(2)),
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.muted)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Form(
            key: _formKey,
            child: TextFormField(
              controller: _areaController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: context.tr('Land Area'),
                  hintText: context.tr('Enter land area'),
                  prefixIcon: Icon(Icons.square_foot_rounded)),
              validator: (value) {
                final area = double.tryParse(value?.trim() ?? '');
                if (area == null || !area.isFinite || area <= 0) {
                  return context.tr('Enter a land area greater than zero.');
                }
                return null;
              },
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<LandAreaUnit>(
            initialValue: _areaUnit,
            decoration: InputDecoration(labelText: context.tr('Unit')),
            items: [
              for (final unit in LandAreaUnit.values)
                DropdownMenuItem(
                    value: unit, child: Text(context.tr(unit.label))),
            ],
            onChanged: (unit) {
              if (unit == null) return;
              setState(() {
                _areaUnit = unit;
                _treeCount = null;
                _convertedAreaSquareMeters = null;
              });
            },
          ),
          const SizedBox(height: 16),
          PrimaryButton(
              label: context.tr('Calculate tree count'),
              icon: Icons.calculate_outlined,
              onPressed: _calculate),
          if (_treeCount != null) ...[
            const SizedBox(height: 20),
            TreeInfoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('Estimated tree count'),
                      style: const TextStyle(
                          fontSize: 13, color: AppColors.muted)),
                  const SizedBox(height: 4),
                  Text(
                      context
                          .tr('{count} trees')
                          .replaceAll('{count}', '$_treeCount'),
                      style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary)),
                  const SizedBox(height: 10),
                  Text(
                    context
                        .tr(
                            'Plant {tree} at about {spacing} m spacing across {area} {unit} ({squareMeters} m²).')
                        .replaceAll('{tree}', tree.name)
                        .replaceAll(
                            '{spacing}', tree.spacingMeters.toStringAsFixed(2))
                        .replaceAll(
                            '{area}',
                            double.parse(_areaController.text.trim())
                                .toStringAsFixed(2))
                        .replaceAll('{unit}', context.tr(_areaUnit.label))
                        .replaceAll('{squareMeters}',
                            _convertedAreaSquareMeters!.toStringAsFixed(0)),
                    style: const TextStyle(
                        fontSize: 13, height: 1.45, color: AppColors.dark),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context
                            .tr(
                                '{percent}% climate suitability · Irrigation: {availability}')
                            .replaceAll('{percent}',
                                '${widget.recommendation.suitabilityPercent}')
                            .replaceAll(
                                '{availability}',
                                context.tr(widget.irrigationAvailable
                                    ? 'available'
                                    : 'not available')) +
                        (widget.soilPH == null
                            ? ''
                            : context.tr(' · Soil pH: {ph}').replaceAll(
                                '{ph}', widget.soilPH!.toStringAsFixed(1))),
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
