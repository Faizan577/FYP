import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../models/plant.dart';
import '../widgets/plant_widgets.dart';
import 'plant_health_upload_screen.dart';

class SupportedPlantsScreen extends StatelessWidget {
  const SupportedPlantsScreen({super.key});

  static final List<_SupportedPlant> _plants = [
    _SupportedPlant(
      plant: _healthPlant('Tomato'),
      apiPlantName: 'Tomato',
      icon: Icons.spa_rounded,
    ),
    _SupportedPlant(
      plant: _healthPlant('Apple Tree'),
      apiPlantName: 'Apple Tree',
      icon: Icons.park_rounded,
    ),
    _SupportedPlant(
      plant: _healthPlant('Corn'),
      apiPlantName: 'Corn',
      icon: Icons.grass_rounded,
    ),
    _SupportedPlant(
      plant: _healthPlant('Grape Vine'),
      apiPlantName: 'Grape Vine',
      icon: Icons.grass_rounded,
    ),
    _SupportedPlant(
      plant: _healthPlant('Strawberry'),
      apiPlantName: 'Strawberry',
      icon: Icons.spa_rounded,
    ),
    _SupportedPlant(
      plant: _healthPlant('Bell Pepper'),
      apiPlantName: 'Pepper Plant',
      icon: Icons.eco_rounded,
    ),
    _SupportedPlant(
      plant: _healthPlant('Squash'),
      apiPlantName: 'Acorn Squash',
      icon: Icons.eco_rounded,
    ),
    _SupportedPlant(
      plant: _healthPlant('Raspberry'),
      apiPlantName: 'Raspberry',
      icon: Icons.spa_rounded,
    ),
  ];

  @override
  Widget build(BuildContext context) => PlantScreenScaffold(
        title: context.tr('Supported Plants'),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            Text(
              context.tr('Choose a plant to check'),
              style: TextStyle(
                color: AppColors.dark,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('Health analysis is available for these plants.'),
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            for (final supportedPlant in _plants) ...[
              _SupportedPlantCard(
                supportedPlant: supportedPlant,
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => PlantHealthUploadScreen(
                      plant: supportedPlant.plant,
                      apiPlantName: supportedPlant.apiPlantName,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      );
}

Plant _healthPlant(String name) => Plant(
      name: name,
      growth: 'moderate',
      soil: 'loamy',
      sunlight: 'full sunlight',
      watering: 'Water weekly',
      fertilizationType: 'Balanced',
      healthSupported: true,
    );

class _SupportedPlant {
  const _SupportedPlant({
    required this.plant,
    required this.apiPlantName,
    required this.icon,
  });

  final Plant plant;
  final String apiPlantName;
  final IconData icon;
}

class _SupportedPlantCard extends StatelessWidget {
  const _SupportedPlantCard({
    required this.supportedPlant,
    required this.onTap,
  });

  final _SupportedPlant supportedPlant;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: PlantInfoCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              PlantVisualAvatar(plant: supportedPlant.plant, size: 58),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(supportedPlant.plant.name),
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.soft,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        context.tr('Supported'),
                        style: TextStyle(
                          color: AppColors.primary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(supportedPlant.icon, color: AppColors.gardenAccent),
              const SizedBox(width: 8),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 16,
                color: AppColors.muted,
              ),
            ],
          ),
        ),
      );
}
