import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const cartoBaseTileUrlTemplate =
    'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';

String? cartoTileUrlTemplate(String key) {
  final value = key.trim();
  return value.isEmpty
      ? null
      : '$cartoBaseTileUrlTemplate?key=${Uri.encodeQueryComponent(value)}';
}

class CartoBasemapUnavailable implements Exception {
  const CartoBasemapUnavailable();

  @override
  String toString() => '배경 지도 요청 실패';
}

class CartoTileClient extends http.BaseClient {
  CartoTileClient(
    this._delegate, {
    this.onAuthenticationNotice,
    this.requestTimeout = const Duration(seconds: 15),
  });

  // Raster tiles need far less; keep a generous per-response ceiling. This
  // is not a process-wide memory budget for concurrent tiles or the cache.
  static const maxResponseBytes = 4 * 1024 * 1024;
  static final _authenticationNoticeEtag = RegExp(
    r'^(?:W/)?"wm-[0-9a-f]+-light"$',
  );
  final http.Client _delegate;
  final VoidCallback? onAuthenticationNotice;
  final Duration requestTimeout;
  final _active = <_TileRead>{};
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw const CartoBasemapUnavailable();
    final read = _TileRead();
    _active.add(read);
    final timer = Timer(requestTimeout, read.fail);
    unawaited(_startRead(request, read));
    try {
      final response = await read.result.future;
      // Observed CARTO notice family, 2026-10-18; retain the provider image.
      // The marker is not an API contract: releases still need real map QA.
      final etag = response.headers['etag']?.trim();
      if (etag != null && _authenticationNoticeEtag.hasMatch(etag)) {
        onAuthenticationNotice?.call();
      }
      return response;
    } catch (_) {
      // flutter_map reports tile errors. Never pass through a URL or API key.
      throw const CartoBasemapUnavailable();
    } finally {
      timer.cancel();
      _active.remove(read);
    }
  }

  Future<void> _startRead(http.BaseRequest request, _TileRead read) async {
    try {
      final response = await _delegate.send(
        _AbortableTileRequest(request, read.abort.future),
      );
      if (read.result.isCompleted ||
          response.statusCode < 200 ||
          response.statusCode >= 300 ||
          (response.contentLength ?? 0) > maxResponseBytes) {
        read.fail();
        _cancel(response.stream.listen(null, onError: (Object _) {}));
        return;
      }
      final subscription = response.stream.listen(
        (chunk) {
          if (read.result.isCompleted) return;
          if (chunk.length > maxResponseBytes - read.bytes.length) {
            read.fail();
          } else {
            read.bytes.add(chunk);
          }
        },
        onError: (Object _, StackTrace _) => read.fail(),
        onDone: () {
          if (read.result.isCompleted) return;
          final bytes = read.bytes.takeBytes();
          if (!_safePngSize(bytes)) {
            read.fail();
            return;
          }
          read.result.complete(
            http.StreamedResponse(
              Stream.value(bytes),
              response.statusCode,
              headers: response.headers,
              contentLength: bytes.length,
            ),
          );
          read.stop();
        },
        cancelOnError: true,
      );
      read.subscription = subscription;
      if (read.result.isCompleted) _cancel(subscription);
    } catch (_) {
      read.fail();
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final read in _active.toList()) {
      read.fail();
    }
    _delegate.close();
  }
}

class _TileRead {
  final result = Completer<http.StreamedResponse>();
  final abort = Completer<void>();
  final bytes = BytesBuilder(copy: false);
  StreamSubscription<List<int>>? subscription;

  void fail() {
    if (!result.isCompleted) {
      result.completeError(const CartoBasemapUnavailable());
    }
    bytes.clear();
    stop();
  }

  void stop() {
    if (!abort.isCompleted) abort.complete();
    final current = subscription;
    if (current != null) _cancel(current);
  }
}

void _cancel(StreamSubscription<List<int>> subscription) {
  // A custom transport may fail cancellation. Never expose its keyed error.
  unawaited(subscription.cancel().catchError((Object _) {}));
}

class _AbortableTileRequest extends http.BaseRequest with http.Abortable {
  _AbortableTileRequest(this.original, this.abortTrigger)
    : super(original.method, original.url) {
    headers.addAll(original.headers);
    contentLength = original.contentLength;
    persistentConnection = original.persistentConnection;
    followRedirects = original.followRedirects;
    maxRedirects = original.maxRedirects;
  }

  final http.BaseRequest original;
  @override
  final Future<void> abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return original.finalize();
  }
}

bool _safePngSize(Uint8List bytes) {
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length < 33) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return false;
  }
  final data = ByteData.sublistView(bytes);
  if (data.getUint32(8) != 13 || data.getUint32(12) != 0x49484452) {
    return false;
  }
  final width = data.getUint32(16);
  final height = data.getUint32(20);
  return width > 0 && height > 0 && width <= 1024 && height <= 1024;
}
