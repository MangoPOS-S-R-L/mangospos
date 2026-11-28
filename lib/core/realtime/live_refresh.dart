// Mantiene una pantalla al día sin salir de ella.
//
// Por qué existe: el shell es un `StatefulShellRoute.indexedStack`, así que
// cada sección se monta UNA vez y queda viva. Una pantalla que carga en
// `initState` no vuelve a leer nada al cambiar de sección y regresar: lo que
// otro equipo cambió solo aparecía cerrando la app. Cada pantalla armaba su
// propio canal (o ninguno), sin re-sincronizar tras una reconexión.
//
// Qué hace, en un solo lugar:
//   1. Escucha por Realtime las tablas que la pantalla muestra, filtradas por
//      negocio en el servidor.
//   2. Agrupa ráfagas de cambios en UNA recarga ([debounce]); si llega otro
//      cambio mientras recarga, repite al terminar (nada se pierde).
//   3. Con la sección oculta no recarga: queda pendiente y se hace al volver
//      a la sección. Al volver, también recarga si lo último leído tiene más
//      de [staleAfter] (tablas fuera de la publicación de Realtime, eventos
//      perdidos).
//   4. Recarga al volver la app al frente y cuando el canal se re-une tras
//      una caída: lo que cambió mientras tanto no llegó por el canal.
//
// No llega por Realtime: borrados (Supabase no filtra DELETE) ni tablas que
// no están en la publicación `supabase_realtime`. Esos casos los cubre el
// punto 3 y la vuelta al frente.
//
// La recarga ([onRefresh]) debe ser SILENCIOSA: sin spinner de pantalla
// completa y sin vaciar la lista si falla.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Una tabla a escuchar. Con [businessId] el servidor manda solo los cambios
/// de ese negocio (`column=eq.businessId`); sin él, solo filtra RLS.
@immutable
class LiveTable {
  final String table;
  final String? businessId;
  final String column;

  const LiveTable(this.table, {this.businessId, this.column = 'business_id'});
}

class LiveRefresh {
  LiveRefresh({
    required this.name,
    required this.tables,
    required this.onRefresh,
    SupabaseClient? client,
    this.debounce = const Duration(milliseconds: 800),
    this.staleAfter = const Duration(seconds: 30),
    this.maxWait = const Duration(seconds: 4),
    bool listenAppLifecycle = true,
    DateTime Function()? now,
  }) : _client = client,
       _listenAppLifecycle = listenAppLifecycle,
       _now = now ?? DateTime.now;

  /// Parte del tópico del canal; único por pantalla.
  final String name;
  final List<LiveTable> tables;
  final Future<void> Function() onRefresh;
  final Duration debounce;
  final Duration staleAfter;

  /// Tope de espera en una ráfaga continua: cada cambio reinicia [debounce],
  /// y con eventos sin pausa (existencias en hora pico) la recarga nunca
  /// llegaría. Pasado este tiempo desde el primer cambio, ya no se reinicia.
  final Duration maxWait;

  /// Null: sin canal (pruebas o sin sesión); lo demás funciona igual.
  final SupabaseClient? _client;
  final bool _listenAppLifecycle;
  final DateTime Function() _now;

  RealtimeChannel? _channel;
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  bool _visible = true;
  bool _pending = false;
  bool _running = false;
  bool _again = false;
  bool _joinedOnce = false;
  bool _disposed = false;
  DateTime? _burstStartedAt;

  /// Última vez que se leyó (la carga inicial cuenta desde [start]).
  DateTime? _lastRefreshAt;

  /// Empieza a escuchar. La pantalla ya hizo su carga inicial.
  void start() {
    if (_disposed) return;
    _lastRefreshAt = _now();
    if (_listenAppLifecycle) {
      _lifecycle = AppLifecycleListener(onResume: changed);
    }
    _subscribe();
  }

  /// La sección pasó a verse o a ocultarse (`TickerMode`).
  void setVisible(bool visible) {
    if (_disposed || visible == _visible) return;
    _visible = visible;
    if (!visible) {
      // Lo que estaba por recargar queda para cuando vuelva.
      if (_timer?.isActive ?? false) _pending = true;
      _timer?.cancel();
      _burstStartedAt = null;
      return;
    }
    final last = _lastRefreshAt;
    final stale = last == null || _now().difference(last) >= staleAfter;
    if (_pending || stale) _schedule();
  }

  /// Algo cambió (evento, reconexión, vuelta al frente): recarga pronto, o
  /// al volver a la sección si está oculta.
  void changed() {
    if (_disposed) return;
    if (!_visible) {
      _pending = true;
      return;
    }
    _schedule();
  }

  void _schedule() {
    _pending = false;
    final now = _now();
    final burstStart = _burstStartedAt ??= now;
    if ((_timer?.isActive ?? false) &&
        now.difference(burstStart) >= maxWait) {
      return; // El timer en marcha sale enseguida; no se pospone más.
    }
    _timer?.cancel();
    _timer = Timer(debounce, _run);
  }

  Future<void> _run() async {
    if (_disposed) return;
    _burstStartedAt = null;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      await onRefresh();
      _lastRefreshAt = _now();
    } catch (e) {
      debugPrint('[LiveRefresh:$name] recarga falló: $e');
    } finally {
      _running = false;
      if (_again && !_disposed) {
        _again = false;
        changed();
      }
    }
  }

  void _subscribe() {
    final client = _client;
    if (client == null || tables.isEmpty) return;
    final scope = tables
        .map((t) => t.businessId)
        .whereType<String>()
        .firstOrNull;
    var channel = client.channel(
      'live:$name:${scope ?? 'rls'}:${identityHashCode(this)}',
    );
    for (final t in tables) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: t.table,
        filter: t.businessId == null
            ? null
            : PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: t.column,
                value: t.businessId,
              ),
        callback: (_) => changed(),
      );
    }
    _channel = channel.subscribe((status, error) {
      if (status != RealtimeSubscribeStatus.subscribed) {
        if (error != null) {
          debugPrint('[LiveRefresh:$name] canal $status: $error');
        }
        return;
      }
      // La primera unión llega con la carga recién hecha; las siguientes son
      // reconexiones y lo que cambió durante la caída no llegó.
      if (_joinedOnce) changed();
      _joinedOnce = true;
    });
  }

  /// Simula la re-unión del canal tras una caída.
  @visibleForTesting
  void debugRejoined() {
    if (_joinedOnce) changed();
    _joinedOnce = true;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _lifecycle?.dispose();
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        await _client?.removeChannel(channel);
      } catch (e) {
        debugPrint('[LiveRefresh:$name] removeChannel falló: $e');
      }
    }
  }
}

/// Engancha un [LiveRefresh] al ciclo de vida de una pantalla: sabe si la
/// sección del shell está a la vista (`TickerMode`) y lo suelta al cerrarse.
mixin LiveRefreshMixin<T extends StatefulWidget> on State<T> {
  LiveRefresh? _liveRefresh;
  bool _sectionVisible = true;

  /// Arranca (o reinicia, p. ej. al cambiar de negocio) la escucha. Llamar
  /// después de la carga inicial.
  void startLiveRefresh({
    required String name,
    required List<LiveTable> tables,
    required Future<void> Function() onRefresh,
    Duration debounce = const Duration(milliseconds: 800),
  }) {
    unawaited(_liveRefresh?.dispose());
    final live = LiveRefresh(
      name: name,
      tables: tables,
      onRefresh: onRefresh,
      client: Supabase.instance.client,
      debounce: debounce,
    );
    _liveRefresh = live;
    live.start();
    live.setVisible(_sectionVisible);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Depender de TickerMode hace que esto corra cada vez que la sección
    // del shell se muestra u oculta.
    _sectionVisible = TickerMode.valuesOf(context).enabled;
    _liveRefresh?.setVisible(_sectionVisible);
  }

  @override
  void dispose() {
    unawaited(_liveRefresh?.dispose());
    _liveRefresh = null;
    super.dispose();
  }
}
