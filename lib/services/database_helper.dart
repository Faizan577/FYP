import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;

class DatabaseHelper {
  DatabaseHelper({sqflite.DatabaseFactory? factory, String? path})
      : _factory = factory,
        _path = path;

  static const databaseName = 'baghbani_users.db';
  static const databaseVersion = 8;
  static String? pathOverride;

  final sqflite.DatabaseFactory? _factory;
  final String? _path;
  Future<sqflite.Database>? _opening;

  Future<sqflite.Database> get database => _opening ??= _open();

  Future<sqflite.Database> _open() async {
    final factory = _factory ?? sqflite.databaseFactory;
    final path = _path ??
        pathOverride ??
        (kIsWeb
            ? databaseName
            : p.join(await sqflite.getDatabasesPath(), databaseName));
    debugPrint('[SQLite] Opening database path: $path');
    final database = await factory.openDatabase(
      path,
      options: sqflite.OpenDatabaseOptions(
        version: databaseVersion,
        onConfigure: (database) => database.execute('PRAGMA foreign_keys = ON'),
        onCreate: (database, version) async {
          debugPrint('[SQLite] Creating schema version $version');
          await _createTables(database);
          await _createCommunityTables(database);
          debugPrint('[SQLite] All schema CREATE statements completed');
        },
        onUpgrade: (database, oldVersion, newVersion) async {
          debugPrint(
            '[SQLite] Upgrading schema from $oldVersion to $newVersion',
          );
          if (oldVersion < 2) {
            await database.execute(
              "ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT 'user'",
            );
            await _createApplicationTables(database);
          }
          if (oldVersion < 3) {
            await _createCommunityTables(database);
          }
          if (oldVersion < 5) {
            await _ensureAuthenticationTables(database);
            await _createApplicationTables(database);
            await _createCommunityTables(database);
          }
          if (oldVersion < 6) {
            await _ensureAuthenticationTables(database);
          }
          if (oldVersion < 7) {
            await _ensureFarmerContactColumns(database);
          }
          if (oldVersion < 8) {
            await _ensureLandContactColumns(database);
          }
        },
      ),
    );
    final tables = await database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
    );
    debugPrint('[SQLite] Database opened: ${database.path}');
    debugPrint(
      '[SQLite] Tables present: ${tables.map((row) => row['name']).join(', ')}',
    );
    return database;
  }

  Future<void> _createTables(sqflite.DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        email TEXT NOT NULL COLLATE NOCASE UNIQUE,
        password_hash TEXT NOT NULL,
        phone TEXT NOT NULL,
        location TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'user',
        whatsapp_number TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');
    debugPrint('[SQLite] Created users table');
    await _createApplicationTables(database);
  }

  Future<void> _ensureAuthenticationTables(
    sqflite.DatabaseExecutor database,
  ) async {
    final userColumns = await database.rawQuery('PRAGMA table_info(users)');
    if (userColumns.isEmpty) {
      await database.execute('''
        CREATE TABLE users (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          email TEXT NOT NULL COLLATE NOCASE UNIQUE,
          password_hash TEXT NOT NULL,
          phone TEXT NOT NULL,
          location TEXT NOT NULL,
          role TEXT NOT NULL DEFAULT 'user',
          whatsapp_number TEXT NOT NULL DEFAULT '',
          address TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL
        )
      ''');
      debugPrint('[SQLite] Created missing users table');
    }
    final columns = await database.rawQuery('PRAGMA table_info(users)');
    final existingColumns = columns.map((column) => column['name']).toSet();
    const requiredColumns = {
      'role': "TEXT NOT NULL DEFAULT 'user'",
      'whatsapp_number': "TEXT NOT NULL DEFAULT ''",
      'address': "TEXT NOT NULL DEFAULT ''",
    };
    for (final entry in requiredColumns.entries) {
      if (existingColumns.contains(entry.key)) continue;
      await database.execute(
        'ALTER TABLE users ADD COLUMN ${entry.key} ${entry.value}',
      );
      debugPrint('[SQLite] Added missing users.${entry.key} column');
    }

    await database.execute('''
      CREATE TABLE IF NOT EXISTS current_session (
        singleton_id INTEGER PRIMARY KEY CHECK (singleton_id = 1),
        user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
        login_time TEXT NOT NULL,
        remember_me INTEGER NOT NULL DEFAULT 1,
        is_guest INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS migration_state (
        migration_key TEXT PRIMARY KEY,
        completed_at TEXT NOT NULL
      )
    ''');
    debugPrint('[SQLite] Ensured authentication tables exist');
  }

  Future<void> _ensureFarmerContactColumns(
    sqflite.DatabaseExecutor database,
  ) async {
    var columns = await database.rawQuery('PRAGMA table_info(farmers)');
    if (columns.isEmpty) {
      await _createCommunityTables(database);
      columns = await database.rawQuery('PRAGMA table_info(farmers)');
    }
    final existingColumns = columns.map((column) => column['name']).toSet();
    const requiredColumns = {
      'whatsapp': "TEXT NOT NULL DEFAULT ''",
      'address': "TEXT NOT NULL DEFAULT ''",
    };
    for (final entry in requiredColumns.entries) {
      if (existingColumns.contains(entry.key)) continue;
      await database.execute(
        'ALTER TABLE farmers ADD COLUMN ${entry.key} ${entry.value}',
      );
      debugPrint('[SQLite] Added missing farmers.${entry.key} column');
    }
  }

  Future<void> _ensureLandContactColumns(
    sqflite.DatabaseExecutor database,
  ) async {
    var columns = await database.rawQuery('PRAGMA table_info(lands)');
    if (columns.isEmpty) {
      await _createApplicationTables(database);
      columns = await database.rawQuery('PRAGMA table_info(lands)');
    }
    final existingColumns = columns.map((column) => column['name']).toSet();
    const requiredColumns = {
      'owner_phone': "TEXT NOT NULL DEFAULT ''",
      'owner_whatsapp': "TEXT NOT NULL DEFAULT ''",
      'owner_address': "TEXT NOT NULL DEFAULT ''",
    };
    for (final entry in requiredColumns.entries) {
      if (existingColumns.contains(entry.key)) continue;
      await database.execute(
        'ALTER TABLE lands ADD COLUMN ${entry.key} ${entry.value}',
      );
      debugPrint('[SQLite] Added missing lands.${entry.key} column');
    }
  }

  Future<void> _createApplicationTables(
    sqflite.DatabaseExecutor database,
  ) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS current_session (
        singleton_id INTEGER PRIMARY KEY CHECK (singleton_id = 1),
        user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
        login_time TEXT NOT NULL,
        remember_me INTEGER NOT NULL DEFAULT 1,
        is_guest INTEGER NOT NULL DEFAULT 0
      )
    ''');
    debugPrint('[SQLite] Created current_session table');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS migration_state (
        migration_key TEXT PRIMARY KEY,
        completed_at TEXT NOT NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS nurseries (
        id TEXT PRIMARY KEY,
        owner_user_id TEXT NOT NULL,
        nursery_name TEXT NOT NULL,
        owner_name TEXT NOT NULL,
        address TEXT NOT NULL,
        phone TEXT NOT NULL,
        city TEXT NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        description TEXT NOT NULL,
        opening_hours TEXT NOT NULL,
        image TEXT NOT NULL,
        approval_status TEXT NOT NULL,
        rating REAL NOT NULL,
        reviews_count INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        is_seed INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_nurseries_owner ON nurseries(owner_user_id)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS plants (
        id TEXT PRIMARY KEY,
        nursery_id TEXT NOT NULL,
        nursery_name TEXT NOT NULL,
        name TEXT NOT NULL,
        scientific_name TEXT NOT NULL,
        category TEXT NOT NULL,
        price REAL NOT NULL CHECK (price >= 0),
        quantity INTEGER NOT NULL CHECK (quantity >= 0),
        height TEXT NOT NULL,
        description TEXT NOT NULL,
        images TEXT NOT NULL,
        availability INTEGER NOT NULL,
        rating REAL NOT NULL,
        created_at TEXT NOT NULL,
        is_seed INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_plants_nursery ON plants(nursery_id)',
    );
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_plants_category ON plants(category)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS orders (
        id TEXT PRIMARY KEY,
        buyer_user_id TEXT NOT NULL,
        buyer_name TEXT NOT NULL,
        buyer_phone TEXT NOT NULL,
        nursery_id TEXT NOT NULL,
        nursery_name TEXT NOT NULL,
        payment_method TEXT NOT NULL,
        status TEXT NOT NULL,
        pickup_address TEXT NOT NULL,
        pickup_notes TEXT,
        order_date TEXT NOT NULL
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_buyer_date ON orders(buyer_user_id, order_date)',
    );
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_nursery ON orders(nursery_id)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS order_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id TEXT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
        plant_id TEXT NOT NULL,
        plant_name TEXT NOT NULL,
        plant_image TEXT NOT NULL,
        quantity INTEGER NOT NULL CHECK (quantity > 0),
        unit_price REAL NOT NULL CHECK (unit_price >= 0)
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_order_items_order ON order_items(order_id)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS carts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS cart_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        cart_id INTEGER NOT NULL REFERENCES carts(id) ON DELETE CASCADE,
        plant_id TEXT NOT NULL,
        plant_name TEXT NOT NULL,
        plant_image TEXT NOT NULL,
        nursery_id TEXT NOT NULL,
        nursery_name TEXT NOT NULL,
        quantity INTEGER NOT NULL CHECK (quantity > 0),
        unit_price REAL NOT NULL CHECK (unit_price >= 0),
        UNIQUE (cart_id, plant_id)
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_cart_items_cart ON cart_items(cart_id)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS favorites (
        user_id TEXT NOT NULL,
        plant_id TEXT NOT NULL,
        PRIMARY KEY (user_id, plant_id)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS favorite_state (
        user_id TEXT PRIMARY KEY,
        initialized INTEGER NOT NULL DEFAULT 1
      )
    ''');
  }

  Future<void> _createCommunityTables(
    sqflite.DatabaseExecutor database,
  ) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS farmers (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        name TEXT NOT NULL,
        location TEXT NOT NULL,
        experience_years INTEGER NOT NULL,
        availability INTEGER NOT NULL,
        rating REAL NOT NULL,
        description TEXT NOT NULL,
        profile_image TEXT,
        reviews_count INTEGER NOT NULL,
        daily_rate TEXT NOT NULL,
        phone TEXT NOT NULL,
        whatsapp TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        is_seed INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS farmer_skills (
        farmer_id TEXT NOT NULL REFERENCES farmers(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        skill TEXT NOT NULL,
        PRIMARY KEY (farmer_id, position)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS farmer_services (
        farmer_id TEXT NOT NULL REFERENCES farmers(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        service TEXT NOT NULL,
        PRIMARY KEY (farmer_id, position)
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_farmers_location ON farmers(location)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS hiring_requests (
        id TEXT PRIMARY KEY,
        sender_user_id TEXT NOT NULL,
        farmer_id TEXT NOT NULL,
        farmer_name TEXT NOT NULL,
        land_location TEXT NOT NULL,
        work_type TEXT NOT NULL,
        duration TEXT NOT NULL,
        message TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_hiring_requests_sender ON hiring_requests(sender_user_id, created_at)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS land_offers (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        owner_name TEXT NOT NULL,
        title TEXT NOT NULL,
        location TEXT NOT NULL,
        acreage TEXT NOT NULL,
        water_source TEXT NOT NULL,
        partnership_type TEXT NOT NULL,
        description TEXT NOT NULL,
        created_at TEXT NOT NULL,
        soil_type TEXT NOT NULL,
        preferred_crop TEXT NOT NULL,
        center_latitude REAL,
        center_longitude REAL,
        perimeter_meters REAL,
        is_seed INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS land_offer_vertices (
        offer_id TEXT NOT NULL REFERENCES land_offers(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        PRIMARY KEY (offer_id, position)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS lands (
        id TEXT PRIMARY KEY,
        owner_user_id TEXT NOT NULL,
        owner_name TEXT NOT NULL,
        land_name TEXT NOT NULL,
        location TEXT NOT NULL,
        area REAL NOT NULL,
        area_unit TEXT NOT NULL,
        soil_type TEXT NOT NULL,
        water_source TEXT NOT NULL,
        preferred_crop TEXT NOT NULL,
        description TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        center_latitude REAL,
        center_longitude REAL,
        perimeter_meters REAL,
        owner_phone TEXT NOT NULL DEFAULT '',
        owner_whatsapp TEXT NOT NULL DEFAULT '',
        owner_address TEXT NOT NULL DEFAULT '',
        is_seed INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_lands_owner ON lands(owner_user_id)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS land_images (
        land_id TEXT NOT NULL REFERENCES lands(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        image TEXT NOT NULL,
        PRIMARY KEY (land_id, position)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS land_vertices (
        land_id TEXT NOT NULL REFERENCES lands(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        PRIMARY KEY (land_id, position)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS land_applications (
        id TEXT PRIMARY KEY,
        land_id TEXT NOT NULL REFERENCES lands(id) ON DELETE CASCADE,
        owner_user_id TEXT NOT NULL,
        farmer_user_id TEXT NOT NULL,
        message TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        farmer_name TEXT NOT NULL,
        experience TEXT NOT NULL,
        skills TEXT NOT NULL,
        location TEXT NOT NULL,
        farmer_photo TEXT
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_land_applications_land ON land_applications(land_id, created_at)',
    );
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_land_applications_farmer ON land_applications(farmer_user_id)',
    );
    await database.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_land_application_farmer_land ON land_applications(land_id, farmer_user_id)',
    );
    await database.execute('''
      CREATE TABLE IF NOT EXISTS demo_notifications (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await database.execute(
      'CREATE INDEX IF NOT EXISTS idx_notifications_user_date ON demo_notifications(user_id, created_at)',
    );
  }

  Future<void> close() async {
    final opening = _opening;
    if (opening == null) return;
    _opening = null;
    await (await opening).close();
  }
}
