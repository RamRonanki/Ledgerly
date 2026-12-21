// Firebase settings for Ledgerly's own project (ledgerly-1125).
// Generated from android/app/google-services.json; Ledgerly is Android-only.
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return android;
    }
    throw UnsupportedError('Ledgerly is only set up for Android.');
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDXvLyxjc3TSEoH3UkIOsxaLp9_YmB1vX0',
    appId: '1:681524707024:android:102c07610f883797e428d5',
    messagingSenderId: '681524707024',
    projectId: 'ledgerly-1125',
    storageBucket: 'ledgerly-1125.firebasestorage.app',
  );
}
