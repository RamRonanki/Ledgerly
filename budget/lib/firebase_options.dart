// Firebase settings for Ledgerly's own project (ledgerly-1125).
// Generated from android/app/google-services.json; Ledgerly is Android-only.
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  /// iPhone OAuth client from the Ledgerly Google project. Null until an iOS
  /// app is registered there; Google sign-in stays unavailable on iPhone.
  static const String? iosGoogleClientId = null;

  static FirebaseOptions get currentPlatform {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return android;
    }
    throw UnsupportedError('Ledgerly is only set up for Android.');
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'REMOVED',
    appId: 'REMOVED',
    messagingSenderId: '000000000000',
    projectId: 'ledgerly-1125',
    storageBucket: 'ledgerly-1125.firebasestorage.app',
  );
}
