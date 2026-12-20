// Placeholder for the emulator-only `demo-sparemint` project. Running
// `tool/firebase_setup.ps1` (which calls `flutterfire configure`) replaces
// this file with the options of the real Firebase project.
// ignore_for_file: type=lint
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.windows:
        return windows;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyDa6olM8JUy0LQdGiSetSQL2vz-X1cpqOI',
    appId: '1:51208858173:web:7d01cc66605cf12fd49854',
    messagingSenderId: '51208858173',
    projectId: 'sparemint-57320',
    authDomain: 'sparemint-57320.firebaseapp.com',
    storageBucket: 'sparemint-57320.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDYPVvqa2Apjnx8dAoGLnLfvoEIbsslrkk',
    appId: '1:51208858173:android:0531e842c8041f0fd49854',
    messagingSenderId: '51208858173',
    projectId: 'sparemint-57320',
    storageBucket: 'sparemint-57320.firebasestorage.app',
  );

  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'AIzaSyDa6olM8JUy0LQdGiSetSQL2vz-X1cpqOI',
    appId: '1:51208858173:web:2b042d1c10af6941d49854',
    messagingSenderId: '51208858173',
    projectId: 'sparemint-57320',
    authDomain: 'sparemint-57320.firebaseapp.com',
    storageBucket: 'sparemint-57320.firebasestorage.app',
  );
}
