import 'package:flutter/material.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../models/land.dart';
import '../../providers/auth_scope.dart';
import '../../widgets/primary_button.dart';
import '../farmer/widgets/community_login_gate.dart';
import 'my_land_listings_screen.dart';
import 'select_farm_boundary_screen.dart';

class OfferLandScreen extends StatefulWidget {
  const OfferLandScreen({super.key, this.land});

  final Land? land;

  @override
  State<OfferLandScreen> createState() => _OfferLandScreenState();
}

class _OfferLandScreenState extends State<OfferLandScreen> {
  final _form = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _locationController = TextEditingController();
  final _acreageController = TextEditingController();
  final _soilTypeController = TextEditingController();
  final _cropController = TextEditingController();
  final _descriptionController = TextEditingController();

  String _selectedAreaUnit = 'Acres';
  String _selectedWaterSource = 'Canal Water';
  String _selectedPartnership = 'Crop Sharing';
  bool _irrigationAvailable = true;
  bool _didInitialize = false;

  final List<String> _areaUnits = [
    'Acres',
    'Kanal',
    'Hectare',
  ];

  final List<String> _waterSources = [
    'Canal Water',
    'Tube-well',
    'Drip System',
    'Canal + Tube-well',
    'Rainfed',
  ];

  final List<String> _partnershipTypes = [
    'Crop Sharing',
    'Full Management',
    'Seasonal Lease',
    'Contract Farming',
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = AuthScope.of(context).profile;
    if (_didInitialize) return;
    _didInitialize = true;
    final land = widget.land;
    if (land != null) {
      _titleController.text = land.landName;
      _locationController.text = land.location;
      _acreageController.text = land.area.toString();
      _selectedAreaUnit =
          _areaUnits.contains(land.areaUnit) ? land.areaUnit : 'Acres';
      _soilTypeController.text =
          land.soilType == 'Not specified' ? '' : land.soilType;
      _cropController.text = land.preferredCrop;
      _descriptionController.text = land.description;
      _irrigationAvailable = land.irrigationAvailable;
      if (_waterSources.contains(land.waterSource)) {
        _selectedWaterSource = land.waterSource;
      }
      return;
    }
    if (_locationController.text.isEmpty &&
        user?.location != null &&
        !user!.isGuest) {
      _locationController.text = user.location;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _locationController.dispose();
    _acreageController.dispose();
    _soilTypeController.dispose();
    _cropController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _continueToBoundarySelection() async {
    final user = AuthScope.of(context).profile;
    if (user == null || user.isGuest) {
      await requireCommunityLogin(
        context,
        actionName: context.tr('offer your land'),
      );
      return;
    }
    if (!_form.currentState!.validate()) return;

    final draft = OfferLandDraft(
      title: _titleController.text.trim(),
      location: _locationController.text.trim(),
      estimatedAreaAcres: double.parse(_acreageController.text.trim()),
      areaUnit: _selectedAreaUnit,
      soilType: _soilTypeController.text.trim().isEmpty
          ? 'Not specified'
          : _soilTypeController.text.trim(),
      preferredCrop: _cropController.text.trim(),
      irrigationAvailable: _irrigationAvailable,
      waterSource: _irrigationAvailable ? _selectedWaterSource : 'Rainfed',
      partnershipType: _selectedPartnership,
      description: _descriptionController.text.trim(),
      existingLand: widget.land,
    );

    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SelectFarmBoundaryScreen(draft: draft),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        title: Text(
          context.tr(widget.land == null ? 'Offer Land' : 'Edit Listing'),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
          children: [
            // Intro Card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Row(
                children: [
                  const Icon(Icons.landscape_rounded,
                      color: AppColors.farmAccent, size: 34),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr(
                            widget.land == null
                                ? 'Find Farmers for Your Land'
                                : 'Update Your Land Listing',
                          ),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.dark,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          context.tr(
                            'List your available acreage, water resources, and partnership terms to connect with experienced growers.',
                          ),
                          style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.muted,
                              height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Listing Title
            _label(context, 'Listing Title'),
            TextFormField(
              controller: _titleController,
              decoration: InputDecoration(
                hintText: context.tr(
                  'e.g. 15 Acres Agricultural Land for Wheat & Cotton',
                ),
                prefixIcon: Icon(Icons.title_rounded, color: AppColors.muted),
              ),
              validator: (v) => v == null || v.trim().isEmpty
                  ? context.tr('Enter a title')
                  : null,
            ),
            const SizedBox(height: 18),

            // Location
            _label(context, 'Land Location / District / Tehsil'),
            TextFormField(
              controller: _locationController,
              decoration: InputDecoration(
                hintText: context.tr('e.g. Near Raiwind Road, Lahore'),
                prefixIcon:
                    Icon(Icons.location_on_outlined, color: AppColors.muted),
              ),
              validator: (v) => v == null || v.trim().isEmpty
                  ? context.tr('Enter land location')
                  : null,
            ),
            const SizedBox(height: 18),

            // Acreage & Area Unit
            _label(context, 'Land Area'),
            TextFormField(
              controller: _acreageController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                hintText: context.tr('e.g. 12'),
                prefixIcon: const Icon(Icons.square_foot_rounded,
                    color: AppColors.muted),
                suffixText: context.tr(_selectedAreaUnit),
              ),
              validator: (v) {
                final area = double.tryParse(v?.trim() ?? '');
                if (area == null || area <= 0) {
                  return context.tr('Enter a valid area');
                }
                return null;
              },
            ),
            const SizedBox(height: 12),

            _label(context, 'Area Unit'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _areaUnits.map((unit) {
                final isSelected = _selectedAreaUnit == unit;
                return ChoiceChip(
                  label: Text(context.tr(unit)),
                  selected: isSelected,
                  selectedColor: AppColors.farmAccent,
                  backgroundColor: AppColors.white,
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isSelected ? Colors.white : AppColors.dark,
                  ),
                  side: BorderSide(
                    color: isSelected ? AppColors.farmAccent : AppColors.border,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  onSelected: (val) {
                    if (val) setState(() => _selectedAreaUnit = unit);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 20),

            _label(context, 'Soil Type (Optional)'),
            TextFormField(
              controller: _soilTypeController,
              decoration: InputDecoration(
                hintText: context.tr('e.g. Loamy, alluvial, sandy'),
                prefixIcon: Icon(Icons.terrain_rounded, color: AppColors.muted),
              ),
            ),
            const SizedBox(height: 18),

            _label(context, 'Preferred Crop'),
            TextFormField(
              controller: _cropController,
              decoration: InputDecoration(
                hintText: context.tr('e.g. Wheat, rice, vegetables'),
                prefixIcon: Icon(Icons.grass_rounded, color: AppColors.muted),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? context.tr('Enter a preferred crop')
                  : null,
            ),
            const SizedBox(height: 18),

            // Irrigation Available Toggle
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Material(
                color: Colors.transparent,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    context.tr('Irrigation Available'),
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.dark,
                    ),
                  ),
                  subtitle: Text(
                    context.tr(
                      _irrigationAvailable
                          ? 'Irrigation water source is available'
                          : 'Rainfed / no active irrigation',
                    ),
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                  value: _irrigationAvailable,
                  activeColor: AppColors.farmAccent,
                  onChanged: (val) =>
                      setState(() => _irrigationAvailable = val),
                ),
              ),
            ),
            const SizedBox(height: 18),

            // Water Source Selection
            _label(context, 'Primary Water Source'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _waterSources.map((source) {
                final isSelected = _selectedWaterSource == source;
                return ChoiceChip(
                  label: Text(context.tr(source)),
                  selected: isSelected,
                  selectedColor: AppColors.farmAccent,
                  backgroundColor: AppColors.white,
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isSelected ? Colors.white : AppColors.dark,
                  ),
                  side: BorderSide(
                    color: isSelected ? AppColors.farmAccent : AppColors.border,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  onSelected: (val) {
                    if (val) setState(() => _selectedWaterSource = source);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 20),

            // Partnership Type Selection
            _label(context, 'Partnership / Service Model'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _partnershipTypes.map((type) {
                final isSelected = _selectedPartnership == type;
                return ChoiceChip(
                  label: Text(context.tr(type)),
                  selected: isSelected,
                  selectedColor: AppColors.primary,
                  backgroundColor: AppColors.white,
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isSelected ? Colors.white : AppColors.dark,
                  ),
                  side: BorderSide(
                    color: isSelected ? AppColors.primary : AppColors.border,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  onSelected: (val) {
                    if (val) setState(() => _selectedPartnership = type);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 20),

            // Description
            _label(context, 'Land Details & Soil Condition'),
            TextFormField(
              controller: _descriptionController,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: context.tr(
                  'Describe soil quality, current standing crops (if any), electricity availability, tractor access, or specific requirements…',
                ),
                alignLabelWithHint: true,
              ),
              validator: (v) => v == null || v.trim().isEmpty
                  ? context.tr('Please describe your land')
                  : null,
            ),
            const SizedBox(height: 28),

            // Next Step Button -> Select Farm Boundary
            PrimaryButton(
              label: 'Select Farm Boundary',
              icon: Icons.map_outlined,
              onPressed: _continueToBoundarySelection,
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          context.tr(text),
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: AppColors.dark,
          ),
        ),
      );
}

class OfferLandLandingScreen extends StatelessWidget {
  const OfferLandLandingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);
    final user = auth.profile;
    final isGuest = auth.isGuest || (user?.isGuest ?? false);
    final ownerUserId = user?.email ?? '';

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        title: Text(context.tr('Offer a Land')),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 32),
          children: [
            // Hero card
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.22),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -20,
                    top: -20,
                    child: Container(
                      width: 120,
                      height: 120,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: AppColors.farmTint,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(
                          Icons.landscape_rounded,
                          color: AppColors.farmAccent,
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        context.tr('Offer Farmland'),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        context.tr(
                          'Publish your agricultural land with farm boundaries and direct contact details for interested farmers.',
                        ),
                        style: TextStyle(
                          color: AppColors.sageLight,
                          fontSize: 13.5,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            Text(
              context.tr('Offer a Land'),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.dark,
              ),
            ),
            const SizedBox(height: 12),

            // Option 1: Add New Land
            _offerOptionCard(
              context,
              icon: Icons.add_circle_outline_rounded,
              title: 'Add New Land',
              subtitle: 'List a new farmland requirement',
              description:
                  'Publish acreage, soil type, water source, and preferred crops to attract growers.',
              tint: AppColors.farmTint,
              accent: AppColors.farmAccent,
              buttonText: 'Add New Land',
              onTap: () async {
                if (isGuest) {
                  await requireCommunityLogin(
                    context,
                    actionName: context.tr('offer your land'),
                  );
                  return;
                }
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const OfferLandScreen(),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),

            // Option 2: My Land Listings
            _offerOptionCard(
              context,
              icon: Icons.format_list_bulleted_rounded,
              title: 'My Land Listings',
              subtitle: 'Manage your published listings',
              description:
                  'View active listings, update land details, boundary, contact info, or close/reopen availability.',
              tint: AppColors.soft,
              accent: AppColors.primary,
              buttonText: 'My Land Listings',
              onTap: () async {
                if (isGuest) {
                  await requireCommunityLogin(
                    context,
                    actionName: context.tr('view your land listings'),
                  );
                  return;
                }
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        MyLandListingsScreen(ownerUserId: ownerUserId),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _offerOptionCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String description,
    required Color tint,
    required Color accent,
    required String buttonText,
    required VoidCallback onTap,
  }) =>
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: AppColors.borderLight),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: tint,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: accent, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr(title),
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.dark,
                        ),
                      ),
                      Text(
                        context.tr(subtitle),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              context.tr(description),
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.muted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                onPressed: onTap,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  context.tr(buttonText),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}
