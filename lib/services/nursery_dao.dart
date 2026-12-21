import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models/cart_item.dart';
import '../models/nursery.dart';
import '../models/plant.dart';
import '../models/plant_order.dart';
import 'database_service.dart';

class NurseryDao {
  NurseryDao(this._databaseService);

  final DatabaseService _databaseService;

  Future<void> close() => _databaseService.close();

  Future<void> initialize({
    required List<Nursery> seedNurseries,
    required List<Plant> seedPlants,
    required List<PlantOrder> seedOrders,
    required List<Nursery> legacyNurseries,
    required List<Plant> legacyPlants,
    required List<PlantOrder> legacyOrders,
    required Map<String, List<String>> legacyFavorites,
  }) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      final migrations = await transaction.query(
        'migration_state',
        columns: ['migration_key'],
        where: 'migration_key = ?',
        whereArgs: ['legacy_nursery_v1'],
        limit: 1,
      );
      if (migrations.isNotEmpty) return;

      for (final nursery in seedNurseries) {
        await transaction.insert(
          'nurseries',
          _nurseryValues(nursery, isSeed: true),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final plant in seedPlants) {
        await transaction.insert(
          'plants',
          _plantValues(plant, isSeed: true),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final order in seedOrders) {
        await _insertOrder(transaction, order, replaceExisting: false);
      }
      for (final nursery in legacyNurseries) {
        await _replaceNursery(transaction, nursery);
      }
      for (final plant in legacyPlants) {
        await transaction.insert(
          'plants',
          _plantValues(plant),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final order in legacyOrders) {
        await _insertOrder(transaction, order, replaceExisting: true);
      }
      for (final entry in legacyFavorites.entries) {
        for (final plantId in entry.value) {
          await transaction.insert(
            'favorites',
            {'user_id': entry.key, 'plant_id': plantId},
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await transaction.insert(
          'favorite_state',
          {'user_id': entry.key},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await transaction.insert('migration_state', {
        'migration_key': 'legacy_nursery_v1',
        'completed_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<List<Nursery>> getNurseries() async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'nurseries',
      orderBy: 'is_seed ASC, created_at DESC',
    );
    return rows.map(_nurseryFromRow).toList();
  }

  Future<Nursery?> getNurseryById(String id) async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'nurseries',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _nurseryFromRow(rows.first);
  }

  Future<Nursery?> getUserNursery(String userId) async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'nurseries',
      where: 'owner_user_id = ?',
      whereArgs: [userId],
      orderBy: 'is_seed ASC, created_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : _nurseryFromRow(rows.first);
  }

  Future<void> registerNursery(Nursery nursery) async {
    final database = await _databaseService.database;
    await database.transaction(
      (transaction) => _replaceNursery(transaction, nursery),
    );
  }

  Future<void> updateNursery(Nursery nursery) async {
    final database = await _databaseService.database;
    final updated = await database.update(
      'nurseries',
      _nurseryValues(nursery),
      where: 'id = ?',
      whereArgs: [nursery.id],
    );
    if (updated == 0) {
      await registerNursery(nursery);
    }
  }

  Future<void> updateNurseryStatus(String nurseryId, String status) async {
    final database = await _databaseService.database;
    await database.update(
      'nurseries',
      {'approval_status': status, 'is_seed': 0},
      where: 'id = ?',
      whereArgs: [nurseryId],
    );
  }

  Future<List<Plant>> getPlants({
    String? nurseryId,
    String? category,
    String? query,
  }) async {
    final database = await _databaseService.database;
    final clauses = <String>[];
    final args = <Object?>[];
    if (nurseryId != null && nurseryId.isNotEmpty) {
      clauses.add('nursery_id = ?');
      args.add(nurseryId);
    }
    if (category != null && category.isNotEmpty && category != 'All') {
      clauses.add('category = ? COLLATE NOCASE');
      args.add(category);
    }
    final rows = await database.query(
      'plants',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'is_seed ASC, created_at DESC',
    );
    var plants = rows.map(_plantFromRow).toList();
    if (query != null && query.trim().isNotEmpty) {
      final term = query.trim().toLowerCase();
      plants = plants.where((plant) {
        return plant.name.toLowerCase().contains(term) ||
            plant.scientificName.toLowerCase().contains(term) ||
            plant.category.toLowerCase().contains(term) ||
            plant.nurseryName.toLowerCase().contains(term);
      }).toList();
    }
    return plants;
  }

  Future<Plant?> getPlantById(String id) async {
    final database = await _databaseService.database;
    final rows = await database.query(
      'plants',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _plantFromRow(rows.first);
  }

  Future<void> addPlant(Plant plant) async {
    final database = await _databaseService.database;
    await database.insert('plants', _plantValues(plant));
  }

  Future<void> updatePlant(Plant plant) async {
    final database = await _databaseService.database;
    await database.insert(
      'plants',
      _plantValues(plant),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deletePlant(String plantId) async {
    final database = await _databaseService.database;
    await database.delete('plants', where: 'id = ?', whereArgs: [plantId]);
    await database.delete(
      'favorites',
      where: 'plant_id = ?',
      whereArgs: [plantId],
    );
  }

  Future<List<PlantOrder>> getAllOrders() async {
    final database = await _databaseService.database;
    return _queryOrders(database, orderBy: 'o.order_date DESC');
  }

  Future<void> placeOrder(PlantOrder order) async {
    final database = await _databaseService.database;
    await database.transaction(
      (transaction) => _insertOrder(transaction, order),
    );
  }

  Future<List<PlantOrder>> getOrdersForUser(String userId) async {
    final database = await _databaseService.database;
    final orders = await _queryOrders(
      database,
      where: 'o.buyer_user_id = ? OR o.buyer_user_id = ?',
      whereArgs: [userId, 'demo_user'],
      orderBy: 'o.order_date DESC',
    );
    return orders;
  }

  Future<List<PlantOrder>> getOrdersForNursery(String nurseryId) async {
    final database = await _databaseService.database;
    return _queryOrders(
      database,
      where: 'o.nursery_id = ?',
      whereArgs: [nurseryId],
      orderBy: 'o.order_date DESC',
    );
  }

  Future<void> syncOrders(List<PlantOrder> orders) async {
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      for (final order in orders) {
        await _insertOrder(transaction, order, replaceExisting: true);
      }
    });
  }

  Future<void> updateOrderStatus(String orderId, String newStatus) async {
    final database = await _databaseService.database;
    await database.update(
      'orders',
      {'status': newStatus},
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  Future<List<String>> getWishlist(
    String userId, {
    required List<String> defaultPlantIds,
  }) async {
    final database = await _databaseService.database;
    return database.transaction((transaction) async {
      await _initializeFavorites(transaction, userId, defaultPlantIds);
      final rows = await transaction.query(
        'favorites',
        columns: ['plant_id'],
        where: 'user_id = ?',
        whereArgs: [userId],
        orderBy: 'rowid',
      );
      return rows.map((row) => row['plant_id']! as String).toList();
    });
  }

  Future<bool> toggleWishlist(
    String userId,
    String plantId, {
    required List<String> defaultPlantIds,
  }) async {
    final database = await _databaseService.database;
    return database.transaction((transaction) async {
      await _initializeFavorites(transaction, userId, defaultPlantIds);
      final existing = await transaction.query(
        'favorites',
        columns: ['plant_id'],
        where: 'user_id = ? AND plant_id = ?',
        whereArgs: [userId, plantId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await transaction.delete(
          'favorites',
          where: 'user_id = ? AND plant_id = ?',
          whereArgs: [userId, plantId],
        );
        return false;
      }
      await transaction.insert(
        'favorites',
        {'user_id': userId, 'plant_id': plantId},
      );
      return true;
    });
  }

  Future<List<CartItem>> getCartItems(String userId) async {
    final database = await _databaseService.database;
    final cartId = await _getCartId(database, userId, createIfMissing: false);
    if (cartId == null) return const [];
    final rows = await database.query(
      'cart_items',
      where: 'cart_id = ?',
      whereArgs: [cartId],
      orderBy: 'id',
    );
    return rows.map(_cartItemFromRow).toList();
  }

  Future<void> addToCart({
    required String userId,
    required Plant plant,
    required int quantity,
  }) async {
    if (quantity <= 0) throw ArgumentError.value(quantity, 'quantity');
    final database = await _databaseService.database;
    await database.transaction((transaction) async {
      final cartId = await _getCartId(
        transaction,
        userId,
        createIfMissing: true,
      );
      await transaction.rawInsert(
        '''
        INSERT INTO cart_items (
          cart_id, plant_id, plant_name, plant_image, nursery_id,
          nursery_name, quantity, unit_price
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(cart_id, plant_id) DO UPDATE SET
          quantity = quantity + excluded.quantity,
          unit_price = excluded.unit_price,
          plant_name = excluded.plant_name,
          plant_image = excluded.plant_image,
          nursery_id = excluded.nursery_id,
          nursery_name = excluded.nursery_name
        ''',
        [
          cartId,
          plant.id,
          plant.name,
          plant.images.isEmpty ? '' : plant.images.first,
          plant.nurseryId,
          plant.nurseryName,
          quantity,
          plant.price,
        ],
      );
    });
  }

  Future<void> updateCartQuantity({
    required String userId,
    required String plantId,
    required int quantity,
  }) async {
    if (quantity <= 0) throw ArgumentError.value(quantity, 'quantity');
    final database = await _databaseService.database;
    final cartId = await _getCartId(database, userId, createIfMissing: false);
    if (cartId == null) throw StateError('The cart does not exist.');
    final updated = await database.update(
      'cart_items',
      {'quantity': quantity},
      where: 'cart_id = ? AND plant_id = ?',
      whereArgs: [cartId, plantId],
    );
    if (updated == 0) throw StateError('The cart item does not exist.');
  }

  Future<void> removeFromCart({
    required String userId,
    required String plantId,
  }) async {
    final database = await _databaseService.database;
    final cartId = await _getCartId(database, userId, createIfMissing: false);
    if (cartId == null) throw StateError('The cart does not exist.');
    final removed = await database.delete(
      'cart_items',
      where: 'cart_id = ? AND plant_id = ?',
      whereArgs: [cartId, plantId],
    );
    if (removed == 0) throw StateError('The cart item does not exist.');
  }

  Future<double> getCartTotal(String userId) async {
    final database = await _databaseService.database;
    final rows = await database.rawQuery(
      '''
      SELECT COALESCE(SUM(quantity * unit_price), 0) AS total
      FROM cart_items
      WHERE cart_id = (SELECT id FROM carts WHERE user_id = ?)
      ''',
      [userId],
    );
    return (rows.single['total'] as num).toDouble();
  }

  Future<List<PlantOrder>> checkoutCart({
    required String userId,
    required String buyerName,
    required String buyerPhone,
    required String pickupAddress,
    String paymentMethod = 'Cash on Pickup',
    String? pickupNotes,
  }) async {
    final database = await _databaseService.database;
    return database.transaction((transaction) async {
      final cartId = await _getCartId(
        transaction,
        userId,
        createIfMissing: false,
      );
      if (cartId == null) throw StateError('Cannot checkout an empty cart.');
      final rows = await transaction.query(
        'cart_items',
        where: 'cart_id = ?',
        whereArgs: [cartId],
        orderBy: 'id',
      );
      if (rows.isEmpty) throw StateError('Cannot checkout an empty cart.');

      final now = DateTime.now();
      final orders = <PlantOrder>[];
      for (var index = 0; index < rows.length; index++) {
        final item = _cartItemFromRow(rows[index]);
        final nurseryRows = await transaction.query(
          'nurseries',
          columns: ['address', 'city'],
          where: 'id = ?',
          whereArgs: [item.nurseryId],
          limit: 1,
        );
        final orderPickupAddress = nurseryRows.isEmpty
            ? pickupAddress
            : '${nurseryRows.single['address']}, '
                '${nurseryRows.single['city']}';
        final order = PlantOrder(
          id: 'ORD-${now.microsecondsSinceEpoch}-$index',
          buyerUserId: userId,
          buyerName: buyerName,
          buyerPhone: buyerPhone,
          nurseryId: item.nurseryId,
          nurseryName: item.nurseryName,
          plantId: item.plantId,
          plantName: item.plantName,
          plantImage: item.plantImage,
          quantity: item.quantity,
          totalPrice: item.totalPrice,
          paymentMethod: paymentMethod,
          status: 'Pending',
          pickupAddress: orderPickupAddress,
          pickupNotes: pickupNotes,
          createdAt: now,
        );
        await _insertOrder(transaction, order);
        orders.add(order);
      }
      await transaction.delete(
        'cart_items',
        where: 'cart_id = ?',
        whereArgs: [cartId],
      );
      return orders;
    });
  }

  Future<List<PlantOrder>> _queryOrders(
    DatabaseExecutor database, {
    String? where,
    List<Object?>? whereArgs,
    required String orderBy,
  }) async {
    final rows = await database.rawQuery(
      '''
      SELECT o.*, i.plant_id, i.plant_name, i.plant_image,
             i.quantity, i.unit_price
      FROM orders o
      JOIN order_items i ON i.order_id = o.id
      ${where == null ? '' : 'WHERE $where'}
      ORDER BY $orderBy, i.id
      ''',
      whereArgs,
    );
    return rows.map(_orderFromRow).toList();
  }

  Future<void> _insertOrder(
    DatabaseExecutor database,
    PlantOrder order, {
    bool replaceExisting = false,
  }) async {
    if (replaceExisting) {
      await database.delete('orders', where: 'id = ?', whereArgs: [order.id]);
    }
    await database.insert('orders', {
      'id': order.id,
      'buyer_user_id': order.buyerUserId,
      'buyer_name': order.buyerName,
      'buyer_phone': order.buyerPhone,
      'nursery_id': order.nurseryId,
      'nursery_name': order.nurseryName,
      'payment_method': order.paymentMethod,
      'status': order.status,
      'pickup_address': order.pickupAddress,
      'pickup_notes': order.pickupNotes,
      'order_date': order.createdAt.toIso8601String(),
    });
    await database.insert('order_items', {
      'order_id': order.id,
      'plant_id': order.plantId,
      'plant_name': order.plantName,
      'plant_image': order.plantImage,
      'quantity': order.quantity,
      'unit_price': order.quantity == 0 ? 0 : order.totalPrice / order.quantity,
    });
  }

  Future<void> _replaceNursery(
    DatabaseExecutor database,
    Nursery nursery,
  ) async {
    await database.delete(
      'nurseries',
      where: 'owner_user_id = ? OR id = ?',
      whereArgs: [nursery.ownerUserId, nursery.id],
    );
    await database.insert('nurseries', _nurseryValues(nursery));
  }

  Future<void> _initializeFavorites(
    DatabaseExecutor database,
    String userId,
    List<String> defaultPlantIds,
  ) async {
    final initialized = await database.query(
      'favorite_state',
      columns: ['user_id'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (initialized.isNotEmpty) return;
    for (final plantId in defaultPlantIds) {
      await database.insert(
        'favorites',
        {'user_id': userId, 'plant_id': plantId},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await database.insert('favorite_state', {'user_id': userId});
  }

  Future<int?> _getCartId(
    DatabaseExecutor database,
    String userId, {
    required bool createIfMissing,
  }) async {
    var rows = await database.query(
      'carts',
      columns: ['id'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (rows.isEmpty && createIfMissing) {
      final id = await database.insert('carts', {
        'user_id': userId,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      rows = [
        {'id': id},
      ];
    }
    return rows.isEmpty ? null : rows.first['id']! as int;
  }

  Map<String, Object?> _nurseryValues(
    Nursery nursery, {
    bool isSeed = false,
  }) =>
      {
        'id': nursery.id,
        'owner_user_id': nursery.ownerUserId,
        'nursery_name': nursery.nurseryName,
        'owner_name': nursery.ownerName,
        'address': nursery.address,
        'phone': nursery.phone,
        'city': nursery.city,
        'latitude': nursery.latitude,
        'longitude': nursery.longitude,
        'description': nursery.description,
        'opening_hours': nursery.openingHours,
        'image': nursery.image,
        'approval_status': nursery.approvalStatus,
        'rating': nursery.rating,
        'reviews_count': nursery.reviewsCount,
        'created_at': nursery.createdAt.toIso8601String(),
        'is_seed': isSeed ? 1 : 0,
      };

  Map<String, Object?> _plantValues(Plant plant, {bool isSeed = false}) => {
        'id': plant.id,
        'nursery_id': plant.nurseryId,
        'nursery_name': plant.nurseryName,
        'name': plant.name,
        'scientific_name': plant.scientificName,
        'category': plant.category,
        'price': plant.price,
        'quantity': plant.quantity,
        'height': plant.height,
        'description': plant.description,
        'images': jsonEncode(plant.images),
        'availability': plant.availability ? 1 : 0,
        'rating': plant.rating,
        'created_at': plant.createdAt.toIso8601String(),
        'is_seed': isSeed ? 1 : 0,
      };

  Nursery _nurseryFromRow(Map<String, Object?> row) => Nursery(
        id: row['id']! as String,
        ownerUserId: row['owner_user_id']! as String,
        nurseryName: row['nursery_name']! as String,
        ownerName: row['owner_name']! as String,
        phone: row['phone']! as String,
        address: row['address']! as String,
        city: row['city']! as String,
        latitude: (row['latitude']! as num).toDouble(),
        longitude: (row['longitude']! as num).toDouble(),
        description: row['description']! as String,
        openingHours: row['opening_hours']! as String,
        image: row['image']! as String,
        approvalStatus: row['approval_status']! as String,
        rating: (row['rating']! as num).toDouble(),
        reviewsCount: row['reviews_count']! as int,
        createdAt: DateTime.parse(row['created_at']! as String),
      );

  Plant _plantFromRow(Map<String, Object?> row) => Plant(
        id: row['id']! as String,
        nurseryId: row['nursery_id']! as String,
        nurseryName: row['nursery_name']! as String,
        name: row['name']! as String,
        scientificName: row['scientific_name']! as String,
        category: row['category']! as String,
        price: (row['price']! as num).toDouble(),
        quantity: row['quantity']! as int,
        height: row['height']! as String,
        description: row['description']! as String,
        images: (jsonDecode(row['images']! as String) as List<dynamic>)
            .map((image) => image as String)
            .toList(),
        availability: row['availability'] == 1,
        rating: (row['rating']! as num).toDouble(),
        createdAt: DateTime.parse(row['created_at']! as String),
      );

  PlantOrder _orderFromRow(Map<String, Object?> row) {
    final quantity = row['quantity']! as int;
    return PlantOrder(
      id: row['id']! as String,
      buyerUserId: row['buyer_user_id']! as String,
      buyerName: row['buyer_name']! as String,
      buyerPhone: row['buyer_phone']! as String,
      nurseryId: row['nursery_id']! as String,
      nurseryName: row['nursery_name']! as String,
      plantId: row['plant_id']! as String,
      plantName: row['plant_name']! as String,
      plantImage: row['plant_image']! as String,
      quantity: quantity,
      totalPrice: quantity * (row['unit_price']! as num).toDouble(),
      paymentMethod: row['payment_method']! as String,
      status: row['status']! as String,
      pickupAddress: row['pickup_address']! as String,
      pickupNotes: row['pickup_notes'] as String?,
      createdAt: DateTime.parse(row['order_date']! as String),
    );
  }

  CartItem _cartItemFromRow(Map<String, Object?> row) => CartItem(
        id: row['id']! as int,
        plantId: row['plant_id']! as String,
        plantName: row['plant_name']! as String,
        plantImage: row['plant_image']! as String,
        nurseryId: row['nursery_id']! as String,
        nurseryName: row['nursery_name']! as String,
        quantity: row['quantity']! as int,
        unitPrice: (row['unit_price']! as num).toDouble(),
      );
}
