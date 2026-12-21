import 'package:sqflite/sqflite.dart';

import '../models/farmer.dart';
import '../models/hiring_request.dart';
import '../models/land.dart';
import '../models/land_application.dart';
import '../models/land_coordinate.dart';
import '../models/land_offer.dart';
import '../models/contact_information.dart';
import 'database_service.dart';

class CommunityDao {
  CommunityDao(this._databaseService);

  final DatabaseService _databaseService;

  Future<void> close() => _databaseService.close();

  Future<void> initializeFarmers({
    required List<Farmer> seedFarmers,
    required List<Farmer> legacyFarmers,
    required List<HiringRequest> legacyRequests,
  }) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      if (await _migrationComplete(transaction, 'legacy_farmers_v1')) return;
      for (final farmer in seedFarmers) {
        await _saveFarmer(transaction, farmer, isSeed: true);
      }
      for (final farmer in legacyFarmers) {
        await _saveFarmer(transaction, farmer);
      }
      for (final request in legacyRequests) {
        await _saveHiringRequest(transaction, request);
      }
      await _markMigrationComplete(transaction, 'legacy_farmers_v1');
    });
  }

  Future<List<Farmer>> getFarmers() async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'farmers',
      orderBy: 'is_seed ASC, rowid',
    );
    final farmers = <Farmer>[];
    for (final row in rows) {
      farmers.add(await _farmerFromRow(database, row));
    }
    return farmers;
  }

  Future<void> addFarmer(Farmer farmer) async {
    final database = await _databaseService.database;
    await database.transaction(
      (transaction) => _saveFarmer(transaction, farmer),
    );
  }

  Future<void> submitHiringRequest(HiringRequest request) async {
    final database = await _databaseService.database;
    await _saveHiringRequest(database, request);
  }

  Future<List<HiringRequest>> getHiringRequests() async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'hiring_requests',
      orderBy: 'created_at DESC, rowid DESC',
    );
    return rows.map(_hiringRequestFromRow).toList();
  }

  Future<void> initializeLandData({
    required List<LandOffer> seedOffers,
    required List<Land> seedLands,
    required List<LandOffer> legacyOffers,
    required List<Land> legacyLands,
    required List<LandApplication> legacyApplications,
  }) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      if (await _migrationComplete(transaction, 'legacy_land_market_v1')) {
        return;
      }
      for (final offer in seedOffers) {
        await _saveLandOffer(transaction, offer, isSeed: true);
      }
      for (final land in seedLands) {
        await _saveLand(transaction, land, isSeed: true);
      }
      for (final offer in legacyOffers) {
        await _saveLandOffer(transaction, offer);
      }
      for (final land in legacyLands) {
        await _saveLand(transaction, land);
      }
      for (final application in legacyApplications) {
        await _saveLandApplication(transaction, application);
      }
      await _markMigrationComplete(transaction, 'legacy_land_market_v1');
    });
  }

  Future<List<LandOffer>> getLandOffers() async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'land_offers',
      orderBy: 'is_seed ASC, created_at DESC',
    );
    final offers = <LandOffer>[];
    for (final row in rows) {
      offers.add(await _landOfferFromRow(database, row));
    }
    return offers;
  }

  Future<void> saveLandOffer(LandOffer offer) async {
    final database = await _databaseService.database;
    await database.transaction(
      (transaction) => _saveLandOffer(transaction, offer),
    );
  }

  Future<void> saveLandOfferWithListing(
    LandOffer offer,
    Land listing,
  ) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      await _saveLandOffer(transaction, offer);
      final existing = await transaction.query(
        'lands',
        columns: ['id'],
        where: 'id = ? AND is_seed = 0',
        whereArgs: [offer.id],
        limit: 1,
      );
      if (existing.isEmpty) await _saveLand(transaction, listing);
    });
  }

  Future<List<Land>> getLands() async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'lands',
      orderBy: 'is_seed ASC, created_at DESC',
    );
    final lands = <Land>[];
    for (final row in rows) {
      lands.add(await _landFromRow(database, row));
    }
    return lands;
  }

  Future<Land?> getLandById(String id) async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'lands',
      where: 'id = ? AND is_seed = 0',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _landFromRow(database, rows.first);
  }

  Future<void> saveLand(Land land) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) => _saveLand(transaction, land));
  }

  Future<void> deleteLand(String landId) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      await transaction.delete('lands', where: 'id = ?', whereArgs: [landId]);
      await transaction.delete(
        'land_offers',
        where: 'id = ?',
        whereArgs: [landId],
      );
    });
  }

  Future<List<LandApplication>> getLandApplications() async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'land_applications',
      orderBy: 'created_at DESC, rowid DESC',
    );
    return rows.map(_landApplicationFromRow).toList();
  }

  Future<void> saveLandApplication(LandApplication application) async {
    final database = await _databaseService.database;
    await _saveLandApplication(database, application);
  }

  Future<void> updateLandApplicationStatus(
    String applicationId,
    String status,
  ) async {
    final database = await _databaseService.database;
    final updated = await database.update(
      'land_applications',
      {'status': status},
      where: 'id = ?',
      whereArgs: [applicationId],
    );
    if (updated == 0) throw StateError('Application not found.');
  }

  Future<int> getApplicationCountForLand(String landId) async {
    final database = await _databaseService.database;
    final rows = await database.rawQuery(
      'SELECT COUNT(*) AS count FROM land_applications WHERE land_id = ?',
      [landId],
    );
    return rows.single['count']! as int;
  }

  Future<void> initializeNotifications(
    List<DemoNotificationRecord> legacyNotifications,
  ) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      if (await _migrationComplete(
        transaction,
        'legacy_notifications_v1',
      )) {
        return;
      }
      for (final notification in legacyNotifications) {
        await _saveNotification(transaction, notification);
      }
      await _markMigrationComplete(transaction, 'legacy_notifications_v1');
    });
  }

  Future<void> addNotification(DemoNotificationRecord notification) async {
    final database = await _databaseService.database;
    await _saveNotification(database, notification);
  }

  Future<List<DemoNotificationRecord>> getNotificationsForUser(
    String userId,
  ) async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'demo_notifications',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC, id DESC',
    );
    return rows.map(DemoNotificationRecord.fromRow).toList();
  }

  Future<void> _saveFarmer(
    DatabaseExecutor database,
    Farmer farmer, {
    bool isSeed = false,
  }) async {
    await database.insert(
      'farmers',
      {
        'id': farmer.id,
        'user_id': farmer.userId,
        'name': farmer.name,
        'location': farmer.location,
        'experience_years': farmer.experienceYears,
        'availability': farmer.availability ? 1 : 0,
        'rating': farmer.rating,
        'description': farmer.description,
        'profile_image': farmer.profileImage,
        'reviews_count': farmer.reviewsCount,
        'daily_rate': farmer.dailyRate,
        'phone': farmer.phone,
        'whatsapp': farmer.whatsapp,
        'address': farmer.address,
        'is_seed': isSeed ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await database.delete(
      'farmer_skills',
      where: 'farmer_id = ?',
      whereArgs: [farmer.id],
    );
    await database.delete(
      'farmer_services',
      where: 'farmer_id = ?',
      whereArgs: [farmer.id],
    );
    for (var index = 0; index < farmer.skills.length; index++) {
      await database.insert('farmer_skills', {
        'farmer_id': farmer.id,
        'position': index,
        'skill': farmer.skills[index],
      });
    }
    for (var index = 0; index < farmer.services.length; index++) {
      await database.insert('farmer_services', {
        'farmer_id': farmer.id,
        'position': index,
        'service': farmer.services[index],
      });
    }
  }

  Future<Farmer> _farmerFromRow(
    DatabaseExecutor database,
    Map<String, Object?> row,
  ) async {
    final skills = await database.query(
      'farmer_skills',
      columns: ['skill'],
      where: 'farmer_id = ?',
      whereArgs: [row['id']],
      orderBy: 'position',
    );
    final services = await database.query(
      'farmer_services',
      columns: ['service'],
      where: 'farmer_id = ?',
      whereArgs: [row['id']],
      orderBy: 'position',
    );
    return Farmer(
      id: row['id']! as String,
      userId: row['user_id']! as String,
      name: row['name']! as String,
      location: row['location']! as String,
      experienceYears: row['experience_years']! as int,
      skills: skills.map((item) => item['skill']! as String).toList(),
      services: services.map((item) => item['service']! as String).toList(),
      availability: row['availability'] == 1,
      rating: (row['rating']! as num).toDouble(),
      description: row['description']! as String,
      profileImage: row['profile_image'] as String?,
      reviewsCount: row['reviews_count']! as int,
      dailyRate: row['daily_rate']! as String,
      phone: row['phone']! as String,
      whatsapp: row['whatsapp']! as String,
      address: row['address']! as String,
    );
  }

  Future<void> _saveHiringRequest(
    DatabaseExecutor database,
    HiringRequest request,
  ) async {
    await database.insert(
      'hiring_requests',
      {
        'id': request.id,
        'sender_user_id': request.senderUserId,
        'farmer_id': request.farmerId,
        'farmer_name': request.farmerName,
        'land_location': request.landLocation,
        'work_type': request.workType,
        'duration': request.duration,
        'message': request.message,
        'status': request.status.name,
        'created_at': request.createdAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  HiringRequest _hiringRequestFromRow(Map<String, Object?> row) =>
      HiringRequest(
        id: row['id']! as String,
        senderUserId: row['sender_user_id']! as String,
        farmerId: row['farmer_id']! as String,
        farmerName: row['farmer_name']! as String,
        landLocation: row['land_location']! as String,
        workType: row['work_type']! as String,
        duration: row['duration']! as String,
        message: row['message']! as String,
        status: RequestStatus.fromString(row['status']! as String),
        createdAt: DateTime.parse(row['created_at']! as String),
      );

  Future<void> _saveLandOffer(
    DatabaseExecutor database,
    LandOffer offer, {
    bool isSeed = false,
  }) async {
    final values = {
      'user_id': offer.userId,
      'owner_name': offer.ownerName,
      'title': offer.title,
      'location': offer.location,
      'acreage': offer.acreage,
      'water_source': offer.waterSource,
      'partnership_type': offer.partnershipType,
      'description': offer.description,
      'created_at': offer.createdAt.toIso8601String(),
      'soil_type': offer.soilType,
      'preferred_crop': offer.preferredCrop,
      'center_latitude': offer.centerLocation?.latitude,
      'center_longitude': offer.centerLocation?.longitude,
      'perimeter_meters': offer.perimeterMeters,
      'is_seed': isSeed ? 1 : 0,
    };
    final existing = await database.query(
      'land_offers',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [offer.id],
      limit: 1,
    );
    if (existing.isEmpty) {
      await database.insert('land_offers', {'id': offer.id, ...values});
    } else {
      await database.update(
        'land_offers',
        values,
        where: 'id = ?',
        whereArgs: [offer.id],
      );
    }
    await database.delete(
      'land_offer_vertices',
      where: 'offer_id = ?',
      whereArgs: [offer.id],
    );
    for (var index = 0; index < offer.polygonCoordinates.length; index++) {
      final point = offer.polygonCoordinates[index];
      await database.insert('land_offer_vertices', {
        'offer_id': offer.id,
        'position': index,
        'latitude': point.latitude,
        'longitude': point.longitude,
      });
    }
  }

  Future<LandOffer> _landOfferFromRow(
    DatabaseExecutor database,
    Map<String, Object?> row,
  ) async {
    final points = await _getCoordinates(
      database,
      'land_offer_vertices',
      'offer_id',
      row['id']! as String,
    );
    final centerLat = row['center_latitude'] as num?;
    final centerLng = row['center_longitude'] as num?;
    return LandOffer(
      id: row['id']! as String,
      userId: row['user_id']! as String,
      ownerName: row['owner_name']! as String,
      title: row['title']! as String,
      location: row['location']! as String,
      acreage: row['acreage']! as String,
      waterSource: row['water_source']! as String,
      partnershipType: row['partnership_type']! as String,
      description: row['description']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
      soilType: row['soil_type']! as String,
      preferredCrop: row['preferred_crop']! as String,
      polygonCoordinates: points,
      centerLocation: centerLat == null || centerLng == null
          ? null
          : LandCoordinate(
              latitude: centerLat.toDouble(),
              longitude: centerLng.toDouble(),
            ),
      perimeterMeters: (row['perimeter_meters'] as num?)?.toDouble(),
    );
  }

  Future<void> _saveLand(
    DatabaseExecutor database,
    Land land, {
    bool isSeed = false,
  }) async {
    final values = {
      'owner_user_id': land.ownerUserId,
      'owner_name': land.ownerName,
      'land_name': land.landName,
      'location': land.location,
      'area': land.area,
      'area_unit': land.areaUnit,
      'soil_type': land.soilType,
      'water_source': land.waterSource,
      'preferred_crop': land.preferredCrop,
      'description': land.description,
      'status': land.status,
      'created_at': land.createdAt.toIso8601String(),
      'center_latitude': land.centerLocation?.latitude,
      'center_longitude': land.centerLocation?.longitude,
      'perimeter_meters': land.perimeterMeters,
      'owner_phone': land.ownerContact.phoneNumber,
      'owner_whatsapp': land.ownerContact.whatsappNumber,
      'owner_address': land.ownerContact.address,
      'is_seed': isSeed ? 1 : 0,
    };
    final existing = await database.query(
      'lands',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [land.id],
      limit: 1,
    );
    if (existing.isEmpty) {
      await database.insert('lands', {'id': land.id, ...values});
    } else {
      await database.update(
        'lands',
        values,
        where: 'id = ?',
        whereArgs: [land.id],
      );
    }
    await database.delete(
      'land_images',
      where: 'land_id = ?',
      whereArgs: [land.id],
    );
    for (var index = 0; index < land.images.length; index++) {
      await database.insert('land_images', {
        'land_id': land.id,
        'position': index,
        'image': land.images[index],
      });
    }
    await database.delete(
      'land_vertices',
      where: 'land_id = ?',
      whereArgs: [land.id],
    );
    for (var index = 0; index < land.polygonCoordinates.length; index++) {
      final point = land.polygonCoordinates[index];
      await database.insert('land_vertices', {
        'land_id': land.id,
        'position': index,
        'latitude': point.latitude,
        'longitude': point.longitude,
      });
    }
  }

  Future<Land> _landFromRow(
    DatabaseExecutor database,
    Map<String, Object?> row,
  ) async {
    final images = await database.query(
      'land_images',
      columns: ['image'],
      where: 'land_id = ?',
      whereArgs: [row['id']],
      orderBy: 'position',
    );
    final points = await _getCoordinates(
      database,
      'land_vertices',
      'land_id',
      row['id']! as String,
    );
    final centerLat = row['center_latitude'] as num?;
    final centerLng = row['center_longitude'] as num?;
    return Land(
      id: row['id']! as String,
      ownerUserId: row['owner_user_id']! as String,
      ownerName: row['owner_name']! as String,
      landName: row['land_name']! as String,
      location: row['location']! as String,
      area: (row['area']! as num).toDouble(),
      areaUnit: row['area_unit']! as String,
      soilType: row['soil_type']! as String,
      waterSource: row['water_source']! as String,
      preferredCrop: row['preferred_crop']! as String,
      description: row['description']! as String,
      images: images.map((image) => image['image']! as String).toList(),
      status: row['status']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
      polygonCoordinates: points,
      centerLocation: centerLat == null || centerLng == null
          ? null
          : LandCoordinate(
              latitude: centerLat.toDouble(),
              longitude: centerLng.toDouble(),
            ),
      perimeterMeters: (row['perimeter_meters'] as num?)?.toDouble(),
      ownerContact: ContactInformation(
        name: row['owner_name']! as String,
        phoneNumber: row['owner_phone']! as String,
        whatsappNumber: row['owner_whatsapp']! as String,
        address: row['owner_address']! as String,
        location: row['location']! as String,
      ),
    );
  }

  Future<List<LandCoordinate>> _getCoordinates(
    DatabaseExecutor database,
    String table,
    String idColumn,
    String id,
  ) async {
    final rows = await database.query(
      table,
      columns: ['latitude', 'longitude'],
      where: '$idColumn = ?',
      whereArgs: [id],
      orderBy: 'position',
    );
    return rows
        .map(
          (row) => LandCoordinate(
            latitude: (row['latitude']! as num).toDouble(),
            longitude: (row['longitude']! as num).toDouble(),
          ),
        )
        .toList();
  }

  Future<void> _saveLandApplication(
    DatabaseExecutor database,
    LandApplication application,
  ) async {
    await database.insert(
      'land_applications',
      {
        'id': application.id,
        'land_id': application.landId,
        'owner_user_id': application.ownerUserId,
        'farmer_user_id': application.farmerUserId,
        'message': application.message,
        'status': application.status,
        'created_at': application.createdAt.toIso8601String(),
        'farmer_name': application.farmerName,
        'experience': application.experience,
        'skills': application.skills,
        'location': application.location,
        'farmer_photo': application.farmerPhoto,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  LandApplication _landApplicationFromRow(Map<String, Object?> row) =>
      LandApplication(
        id: row['id']! as String,
        landId: row['land_id']! as String,
        ownerUserId: row['owner_user_id']! as String,
        farmerUserId: row['farmer_user_id']! as String,
        message: row['message']! as String,
        status: row['status']! as String,
        createdAt: DateTime.parse(row['created_at']! as String),
        farmerName: row['farmer_name']! as String,
        experience: row['experience']! as String,
        skills: row['skills']! as String,
        location: row['location']! as String,
        farmerPhoto: row['farmer_photo'] as String?,
      );

  Future<void> _saveNotification(
    DatabaseExecutor database,
    DemoNotificationRecord notification,
  ) async {
    await database.insert('demo_notifications', {
      'user_id': notification.userId,
      'title': notification.title,
      'body': notification.body,
      'created_at': notification.createdAt.toIso8601String(),
    });
  }

  Future<bool> _migrationComplete(
    DatabaseExecutor database,
    String key,
  ) async {
    final rows = await database.query(
      'migration_state',
      columns: ['migration_key'],
      where: 'migration_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> _markMigrationComplete(
    DatabaseExecutor database,
    String key,
  ) async {
    await database.insert(
      'migration_state',
      {
        'migration_key': key,
        'completed_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }
}

class DemoNotificationRecord {
  const DemoNotificationRecord({
    required this.userId,
    required this.title,
    required this.body,
    required this.createdAt,
  });

  final String userId;
  final String title;
  final String body;
  final DateTime createdAt;

  factory DemoNotificationRecord.fromRow(Map<String, Object?> row) =>
      DemoNotificationRecord(
        userId: row['user_id']! as String,
        title: row['title']! as String,
        body: row['body']! as String,
        createdAt: DateTime.parse(row['created_at']! as String),
      );
}
