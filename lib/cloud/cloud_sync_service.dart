// ============================================================================
// CLOUD SYNC SERVICE
// Copies the student's progress to Firestore so a parent can see it on the
// hosted Parent Dashboard (main_parent_web.dart) from their own phone or PC.
//
// - Off until Firebase is configured (lib/firebase_options.dart regenerated
//   by `flutterfire configure`) AND a parent signs in under Settings ->
//   Parent dashboard sync. Until then nothing leaves the device.
// - One family account (email + password) is used both here and on the web
//   dashboard; firestore.rules lets each account read/write only its own
//   families/{uid}/... documents.
// - Syncs on start-up, whenever the app goes to the background, and on
//   demand; automatic syncs are throttled to one per [minInterval].
//   Firestore queues the write offline if there is no network and sends it
//   later, so a sync while offline is not lost.
// ============================================================================

import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../firebase_options.dart';
import '../services/local_parent_data.dart';
import '../services/parent_data.dart';
import 'sync_payload.dart';

class CloudSyncService with WidgetsBindingObserver {
  CloudSyncService._();
  static final CloudSyncService instance = CloudSyncService._();

  static const _kDeviceId = 'cloud_device_id';
  static const _kLastSync = 'cloud_last_sync';
  static const Duration minInterval = Duration(minutes: 5);

  /// Set with --dart-define=FIREBASE_EMULATOR_HOST=localhost to run against
  /// the local Firebase emulators (development and testing only).
  static const emulatorHost = String.fromEnvironment('FIREBASE_EMULATOR_HOST');

  /// Points Auth and Firestore at local emulators when [emulatorHost] is set.
  static Future<void> connectEmulatorsIfRequested() async {
    if (emulatorHost.isEmpty) return;
    await FirebaseAuth.instance.useAuthEmulator(emulatorHost, 9099);
    FirebaseFirestore.instance.useFirestoreEmulator(emulatorHost, 8080);
  }

  /// True once Firebase initialised (i.e. the project is configured).
  bool available = false;
  bool _syncing = false;

  /// Initialise Firebase if configured. Never throws: an unconfigured or
  /// offline app simply runs without sync.
  Future<void> init() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform);
        await connectEmulatorsIfRequested();
      }
      available = true;
    } catch (e) {
      debugPrint('Cloud sync disabled: $e');
      available = false;
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    // Fire and forget: don't hold up app start-up on the network.
    syncNow();
  }

  User? get user => available ? FirebaseAuth.instance.currentUser : null;

  Future<void> signIn(String email, String password) async {
    await FirebaseAuth.instance
        .signInWithEmailAndPassword(email: email.trim(), password: password);
    await syncNow(force: true);
  }

  Future<void> createAccount(String email, String password) async {
    await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email.trim(), password: password);
    await syncNow(force: true);
  }

  Future<void> signOut() => FirebaseAuth.instance.signOut();

  Future<DateTime?> lastSync() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLastSync);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      syncNow();
    }
  }

  /// Uploads this device's full history. Returns false if sync is off, not
  /// signed in, throttled, or failed.
  Future<bool> syncNow({bool force = false}) async {
    final u = user;
    if (u == null || _syncing) return false;
    _syncing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = DateTime.tryParse(prefs.getString(_kLastSync) ?? '');
      if (!force &&
          last != null &&
          DateTime.now().difference(last) < minInterval) {
        return false;
      }
      final deviceId = await _deviceId(prefs);
      final payload = buildDevicePayload(
        data: await loadLocalParentData(),
        deviceId: deviceId,
        platform: kIsWeb ? 'web' : defaultTargetPlatform.name,
        now: DateTime.now(),
      )..['updatedAt'] = FieldValue.serverTimestamp();
      // Not awaited for the server: Firestore commits locally at once and
      // retries the upload itself, so going offline/background is safe.
      FirebaseFirestore.instance
          .collection('families')
          .doc(u.uid)
          .collection('devices')
          .doc(deviceId)
          .set(payload)
          .catchError((Object e) => debugPrint('Cloud sync failed: $e'));
      await prefs.setString(_kLastSync, DateTime.now().toIso8601String());
      return true;
    } catch (e) {
      debugPrint('Cloud sync failed: $e');
      return false;
    } finally {
      _syncing = false;
    }
  }

  static Future<String> _deviceId(SharedPreferences prefs) async {
    final existing = prefs.getString(_kDeviceId);
    if (existing != null) return existing;
    final r = Random.secure();
    final id = List.generate(16, (_) => r.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    await prefs.setString(_kDeviceId, id);
    return id;
  }

  /// Reads and merges every device of the signed-in family (web dashboard).
  static Future<ParentData> loadFamilyData() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) throw StateError('Not signed in');
    final snap = await FirebaseFirestore.instance
        .collection('families')
        .doc(u.uid)
        .collection('devices')
        .get();
    return mergeDevicePayloads(
      snap.docs.map((d) => d.data()).toList(),
      updatedAt: (doc) => (doc['updatedAt'] as Timestamp?)?.toDate(),
    );
  }
}
