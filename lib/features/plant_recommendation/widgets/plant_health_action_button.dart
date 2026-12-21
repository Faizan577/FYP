import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../widgets/primary_button.dart';
import '../models/plant_recommendation.dart';
import '../screens/plant_health_upload_screen.dart';

class PlantHealthActionButton extends StatelessWidget {
  const PlantHealthActionButton({
    super.key,
    required this.recommendation,
    this.picker,
  });

  final PlantRecommendation recommendation;
  final ImagePicker? picker;

  void _openUpload(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PlantHealthUploadScreen(
          plant: recommendation.plant,
          picker: picker,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!recommendation.plant.healthSupported) return const SizedBox.shrink();
    return PrimaryButton(
      label: 'Check Health',
      icon: Icons.health_and_safety_outlined,
      height: 44,
      borderRadius: 14,
      onPressed: () => _openUpload(context),
    );
  }
}
