import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/primary_button.dart';
import '../widgets/plant_widgets.dart';
import 'supported_plants_screen.dart';

class PlantHealthIntroScreen extends StatelessWidget {
  const PlantHealthIntroScreen({super.key});

  @override
  Widget build(BuildContext context) => PlantScreenScaffold(
        title: context.tr('Plant Health Analysis'),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            Container(
              height: 190,
              decoration: BoxDecoration(
                color: AppColors.gardenTint,
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Center(
                child: Icon(
                  Icons.health_and_safety_rounded,
                  color: AppColors.gardenAccent,
                  size: 82,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              context.tr('Check the health of your plant'),
              style: TextStyle(
                fontSize: 24,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: AppColors.dark,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              context.tr(
                'Choose a supported plant and upload a clear photo to check for common health concerns.',
              ),
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: 22),
            PlantInfoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _HealthIntroHighlight(
                    icon: Icons.eco_outlined,
                    text: context.tr(
                      'Select one of the supported garden plants',
                    ),
                  ),
                  SizedBox(height: 14),
                  _HealthIntroHighlight(
                    icon: Icons.photo_camera_back_outlined,
                    text: context.tr(
                      'Take a photo or choose one from your gallery',
                    ),
                  ),
                  SizedBox(height: 14),
                  _HealthIntroHighlight(
                    icon: Icons.health_and_safety_outlined,
                    text: context.tr(
                      'Review the health estimate and care guidance',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            PrimaryButton(
              label: context.tr('View Supported Plants'),
              icon: Icons.arrow_forward_rounded,
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => const SupportedPlantsScreen(),
                ),
              ),
            ),
          ],
        ),
      );
}

class _HealthIntroHighlight extends StatelessWidget {
  const _HealthIntroHighlight({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, size: 21, color: AppColors.gardenAccent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.dark,
                height: 1.35,
              ),
            ),
          ),
        ],
      );
}
