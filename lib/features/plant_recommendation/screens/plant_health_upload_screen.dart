import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/primary_button.dart';
import '../models/plant.dart';
import '../services/plant_health_api_service.dart';
import '../widgets/plant_health_image_picker.dart';
import '../widgets/plant_widgets.dart';
import 'plant_health_result_screen.dart';

class PlantHealthUploadScreen extends StatelessWidget {
  const PlantHealthUploadScreen({
    super.key,
    required this.plant,
    this.apiPlantName,
    this.picker,
    this.service,
  });

  final Plant plant;
  final String? apiPlantName;
  final ImagePicker? picker;
  final PlantHealthApiService? service;

  Future<void> _selectImage(
    BuildContext context,
    ImageSource source,
  ) async {
    final image = await PlantHealthImagePicker(picker: picker)
        .pickFromSource(context, source);
    if (image == null || !context.mounted) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PlantHealthResultScreen(
          plant: plant,
          image: image,
          apiPlantName: apiPlantName,
          service: service,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PlantScreenScaffold(
        title: context.tr('Upload Plant Image'),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            Text(
              context.tr('Selected Plant'),
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            PlantInfoCard(
              child: Row(
                children: [
                  PlantVisualAvatar(plant: plant, size: 64),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      plant.name,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.check_circle_rounded,
                    color: AppColors.primary,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text(
              context.tr('Choose a photo source'),
              style: TextStyle(
                color: AppColors.dark,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            PrimaryButton(
              label: context.tr('Camera'),
              icon: Icons.camera_alt_outlined,
              onPressed: () => _selectImage(context, ImageSource.camera),
            ),
            const SizedBox(height: 12),
            PrimaryButton(
              label: context.tr('Gallery'),
              icon: Icons.photo_library_outlined,
              outlined: true,
              onPressed: () => _selectImage(context, ImageSource.gallery),
            ),
          ],
        ),
      );
}
