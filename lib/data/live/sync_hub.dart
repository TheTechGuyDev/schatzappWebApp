import 'dart:js_interop';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

/// One shared helper so the web never misses a change: it refreshes every
/// registered live view when the tab regains focus or the network comes back,
/// and keeps Realtime authorized when the Supabase token refreshes.
class SyncHub {
  SyncHub._();
  static final SyncHub instance = SyncHub._();

  final Set<void Function()> _listeners = {};
  bool _started = false;

  /// A live view registers its refresh here (and unregisters on dispose).
  void register(void Function() onRefresh) => _listeners.add(onRefresh);
  void unregister(void Function() onRefresh) => _listeners.remove(onRefresh);

  void _refreshAll() {
    for (final l in _listeners.toList()) {
      try {
        l();
      } catch (_) {}
    }
  }

  void start() {
    if (_started) return;
    _started = true;

    // Tab becomes visible again.
    web.document.addEventListener(
      'visibilitychange',
      ((web.Event _) {
        if (web.document.visibilityState == 'visible') _refreshAll();
      }).toJS,
    );

    // Back online.
    web.window.addEventListener('online', ((web.Event _) => _refreshAll()).toJS);

    // Keep Realtime authorized when the auth token refreshes, so channels keep
    // receiving rows the user is allowed to see.
    Supabase.instance.client.auth.onAuthStateChange.listen((data) {
      final token = data.session?.accessToken;
      if (data.event == AuthChangeEvent.tokenRefreshed && token != null) {
        try {
          Supabase.instance.client.realtime.setAuth(token);
        } catch (_) {}
      }
    });
  }
}
