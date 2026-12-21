import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/localization/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../models/land.dart';
import '../../services/admin_sync_service.dart';
import '../../services/land_service.dart';
import '../../utils/land_geometry.dart';
import '../../widgets/land_boundary_map.dart';
import 'offer_land_screen.dart';

class ManageLandListingScreen extends StatefulWidget {
  const ManageLandListingScreen({
    super.key,
    required this.land,
    required this.ownerUserId,
  });

  final Land land;
  final String ownerUserId;

  @override
  State<ManageLandListingScreen> createState() =>
      _ManageLandListingScreenState();
}

class _ManageLandListingScreenState extends State<ManageLandListingScreen> {
  final _service = LandService();
  late Land _land;

  @override
  void initState() {
    super.initState();
    _land = widget.land;
  }

  Future<void> _editListing() async {
    final updated = await Navigator.push<Land?>(
      context,
      MaterialPageRoute<Land?>(
        builder: (_) => OfferLandScreen(land: _land),
      ),
    );
    // Reload land from service in case it was updated
    final lands = await _service.getLandsByOwner(widget.ownerUserId);
    final current = lands.where((item) => item.id == _land.id);
    if (mounted && current.isNotEmpty) {
      setState(() {
        _land = current.first;
      });
    } else if (updated != null && mounted) {
      setState(() => _land = updated);
    }
  }

  Future<void> _toggleCloseListing() async {
    final willClose = _land.status.toLowerCase() != 'closed';
    final newStatus = willClose ? 'Closed' : 'Available';

    try {
      final updated = _land.copyWith(status: newStatus);
      await _service.updateLand(updated);
      if (!mounted) return;
      setState(() => _land = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            willClose
                ? context.tr('Listing has been closed to new applicants.')
                : context.tr('Listing is now available for applicants.'),
          ),
          backgroundColor: willClose ? AppColors.muted : AppColors.farmAccent,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context
              .tr('Could not update status: {error}')
              .replaceAll('{error}', '$error')),
        ),
      );
    }
  }

  Future<void> _deleteListing() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.cream,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          context.tr('Delete Listing?'),
          style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.dark),
        ),
        content: Text(
          context.tr(
              'This will permanently delete this land listing. This action cannot be undone.'),
          style: const TextStyle(
              fontSize: 13.5, color: AppColors.muted, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE53935),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Delete')),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await _service.deleteLand(_land.id, widget.ownerUserId);
      await AdminSyncService().deleteListing(_land.id);
      if (!mounted) return;
      Navigator.pop(
          context, true); // return to listings screen with deleted flag
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context
              .tr('Could not delete listing: {error}')
              .replaceAll('{error}', '$error')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isClosed = _land.status.toLowerCase() == 'closed';
    final image = _land.images.isEmpty ? null : _land.images.first;

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        title: Text(context.tr('Manage Listing')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
        children: [
          // Farm Boundary Map or fallback placeholder
          if (_land.hasBoundary || _land.centerLocation != null)
            LandBoundaryMap(
              points: _land.polygonCoordinates,
              centerPoint: _land.centerLocation,
              editable: false,
              initialMapType: MapType.satellite,
              height: 220,
              borderRadius: 22,
            )
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: image != null && image.startsWith('http')
                  ? Image.network(
                      image,
                      height: 200,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _placeholderImage(),
                    )
                  : _placeholderImage(),
            ),
          const SizedBox(height: 18),

          // Land Name and Status
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  _land.landName,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppColors.dark,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _statusChip(isClosed ? 'Closed' : 'Available', isClosed),
            ],
          ),
          const SizedBox(height: 10),

          // Location
          Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 18,
                color: AppColors.farmAccent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _land.location,
                  style: const TextStyle(
                    fontSize: 14.5,
                    color: AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Feature chips
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _infoChip(
                icon: Icons.square_foot_rounded,
                text:
                    '${_land.area % 1 == 0 ? _land.area.toInt() : _land.area} ${context.tr(_land.areaUnit)}',
              ),
              if (_land.perimeterMeters != null && _land.perimeterMeters! > 0)
                _infoChip(
                  icon: Icons.straighten_rounded,
                  text: context.tr('Perimeter: {perimeter}').replaceAll(
                      '{perimeter}',
                      LandGeometry.formatPerimeter(_land.perimeterMeters!)),
                ),
              _infoChip(
                icon: Icons.grass_rounded,
                text: context.tr(_land.preferredCrop),
              ),
              _infoChip(
                icon: Icons.water_drop_outlined,
                text: context.tr(_land.waterSource),
              ),
              _infoChip(
                icon: Icons.terrain_rounded,
                text: context.tr(_land.soilType),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Direct Contact Summary Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('Published Contact Information'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.dark,
                  ),
                ),
                const SizedBox(height: 10),
                _contactInfoRow(Icons.person_outline_rounded, _land.ownerName),
                if (_land.ownerPhone.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  _contactInfoRow(Icons.phone_outlined, _land.ownerPhone),
                ],
                if (_land.ownerWhatsapp.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  _contactInfoRow(Icons.chat_outlined, _land.ownerWhatsapp),
                ],
                const SizedBox(height: 6),
                _contactInfoRow(Icons.home_outlined, _land.ownerAddress),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // About This Land Description
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('About this land'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.dark,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _land.description.isEmpty
                      ? context.tr('No additional description provided.')
                      : _land.description,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Manage Actions: Edit Listing, Close Listing, Delete Listing
          Text(
            context.tr('Listing Actions'),
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.dark,
            ),
          ),
          const SizedBox(height: 12),

          // Edit Listing Button
          OutlinedButton.icon(
            onPressed: _editListing,
            icon: const Icon(Icons.edit_outlined),
            label: Text(context.tr('Edit Listing')),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.primary,
              minimumSize: const Size.fromHeight(48),
              side: const BorderSide(color: AppColors.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Close / Reopen Listing Button
          OutlinedButton.icon(
            onPressed: _toggleCloseListing,
            icon: Icon(isClosed
                ? Icons.restart_alt_rounded
                : Icons.inventory_2_outlined),
            label:
                Text(context.tr(isClosed ? 'Reopen Listing' : 'Close Listing')),
            style: OutlinedButton.styleFrom(
              foregroundColor:
                  isClosed ? AppColors.farmAccent : AppColors.muted,
              minimumSize: const Size.fromHeight(48),
              side: const BorderSide(color: AppColors.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Delete Listing Button
          TextButton.icon(
            onPressed: _deleteListing,
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text(context.tr('Delete Listing')),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFE53935),
              minimumSize: const Size.fromHeight(48),
            ),
          ),
        ],
      ),
    );
  }

  Widget _contactInfoRow(IconData icon, String value) => Row(
        children: [
          Icon(icon, size: 16, color: AppColors.farmAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13.5, color: AppColors.dark),
            ),
          ),
        ],
      );

  Widget _placeholderImage() => Container(
        height: 200,
        width: double.infinity,
        color: AppColors.farmTint,
        child: const Icon(
          Icons.landscape_rounded,
          color: AppColors.farmAccent,
          size: 56,
        ),
      );

  Widget _infoChip({required IconData icon, required String text}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.farmTint,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: AppColors.farmAccent),
            const SizedBox(width: 6),
            Text(
              context.tr(text),
              style: const TextStyle(
                color: AppColors.dark,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );

  Widget _statusChip(String label, bool isClosed) {
    final color = isClosed ? AppColors.muted : AppColors.farmAccent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        context.tr(label),
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
