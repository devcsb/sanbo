import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sanbo/shared/widgets/carto_basemap.dart';

void main() {
  final uri = Uri.parse(
    'https://example.invalid/tile.png?key=private-test-key',
  );
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
  );
  const limit = 4 * 1024 * 1024;

  for (final declared in <int?>[null, 1]) {
    test('actual byte overflow cancels body with length $declared', () async {
      var cancelled = false;
      final body = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      final client = CartoTileClient(
        MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            body.stream,
            200,
            contentLength: declared,
          );
        }),
      );
      addTearDown(client.close);
      final result = expectLater(
        client.get(uri),
        throwsA(isA<CartoBasemapUnavailable>()),
      );
      body.add(png);
      body.add(Uint8List(limit - png.length));
      body.add([0]);
      await result.timeout(const Duration(seconds: 2));
      expect(cancelled, isTrue);
      await body.close();
    });
  }

  test('body exactly at the byte limit is retained', () async {
    final bytes = Uint8List(limit)..setRange(0, png.length, png);
    final client = CartoTileClient(
      MockClient((_) async => http.Response.bytes(bytes, 200)),
    );
    addTearDown(client.close);
    expect((await client.get(uri)).bodyBytes.length, limit);
  });

  for (final status in [200, 403]) {
    test(
      'rejects metadata or HTTP error before waiting for body $status',
      () async {
        var cancelled = false;
        final body = StreamController<List<int>>(
          onCancel: () => cancelled = true,
        );
        final client = CartoTileClient(
          MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              body.stream,
              status,
              contentLength: status == 200 ? limit + 1 : null,
            ),
          ),
        );
        addTearDown(client.close);
        await expectLater(
          client.get(uri),
          throwsA(isA<CartoBasemapUnavailable>()),
        ).timeout(const Duration(seconds: 2));
        expect(cancelled, isTrue);
        await body.close();
      },
    );
  }

  for (final dimensions in [
    (0, 1),
    (1, 0),
    (1025, 1),
    (1, 1025),
    (0x7fffffff, 1),
  ]) {
    test('rejects unsafe PNG size $dimensions before decoding', () async {
      final bytes = Uint8List.fromList(png);
      final header = ByteData.sublistView(bytes);
      header.setUint32(16, dimensions.$1);
      header.setUint32(20, dimensions.$2);
      final client = CartoTileClient(
        MockClient((_) async => http.Response.bytes(bytes, 200)),
      );
      addTearDown(client.close);
      await expectLater(
        client.get(uri),
        throwsA(isA<CartoBasemapUnavailable>()),
      );
    });
  }

  test('non PNG content is rejected', () async {
    final client = CartoTileClient(
      MockClient((_) async => http.Response('not a PNG', 200)),
    );
    addTearDown(client.close);
    await expectLater(client.get(uri), throwsA(isA<CartoBasemapUnavailable>()));
  });

  test('deadline cancels a body without closing a healthy request', () async {
    var cancelled = false;
    Future<void>? aborted;
    final body = StreamController<List<int>>(onCancel: () => cancelled = true);
    final client = CartoTileClient(
      MockClient.streaming((request, _) async {
        if (request.url.path == '/healthy') {
          return http.StreamedResponse(Stream.value(png), 200);
        }
        if (request is http.Abortable) {
          aborted = request.abortTrigger;
        }
        return http.StreamedResponse(body.stream, 200);
      }),
      requestTimeout: const Duration(milliseconds: 300),
    );
    addTearDown(client.close);
    final result = expectLater(
      client.get(uri),
      throwsA(isA<CartoBasemapUnavailable>()),
    );
    await result;
    expect(cancelled, isTrue);
    expect(aborted, isNotNull);
    await aborted;
    final healthy = client.get(uri.replace(path: '/healthy'));
    expect((await healthy).bodyBytes, png);
    await body.close();
  });

  test('closing aborts pending headers and cancels a late body', () async {
    var cancelled = false;
    final pending = Completer<http.StreamedResponse>();
    final body = StreamController<List<int>>(onCancel: () => cancelled = true);
    final client = CartoTileClient(
      MockClient.streaming((_, _) => pending.future),
    );
    final result = expectLater(
      client.get(uri),
      throwsA(isA<CartoBasemapUnavailable>()),
    );
    client.close();
    await result;
    pending.complete(http.StreamedResponse(body.stream, 200));
    await Future<void>.delayed(Duration.zero);
    expect(cancelled, isTrue);
    await body.close();
    await expectLater(client.get(uri), throwsA(isA<CartoBasemapUnavailable>()));
  });

  for (final headers in [false, true]) {
    for (final close in [false, true]) {
      test('IOClient disconnects with headers=$headers close=$close', () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final disconnected = Completer<void>();
        final received = Completer<void>();
        final readingBody = Completer<void>();
        final sockets = <Socket>[];
        server.listen((socket) {
          sockets.add(socket);
          unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
          var sent = false;
          socket.listen(
            (_) {
              if (sent) return;
              sent = true;
              received.complete();
              if (headers) {
                socket.add(
                  ascii.encode(
                    'HTTP/1.1 200 OK\r\nContent-Length: 10000\r\n\r\n',
                  ),
                );
                socket.add(png.take(10).toList());
              }
            },
            onDone: () {
              if (!disconnected.isCompleted) disconnected.complete();
            },
            onError: (Object _) {
              if (!disconnected.isCompleted) disconnected.complete();
            },
          );
        });
        final client = CartoTileClient(
          _ObservedIOClient(readingBody),
          requestTimeout: close
              ? const Duration(seconds: 15)
              : const Duration(seconds: 1),
        );
        addTearDown(() async {
          client.close();
          for (final socket in sockets) {
            socket.destroy();
          }
          await server.close();
        });
        final result = expectLater(
          client.get(Uri.parse('http://127.0.0.1:${server.port}/tile')),
          throwsA(isA<CartoBasemapUnavailable>()),
        );
        await received.future.timeout(const Duration(seconds: 3));
        if (headers) {
          await readingBody.future.timeout(const Duration(seconds: 3));
        }
        if (close) client.close();
        await result;
        await disconnected.future.timeout(const Duration(seconds: 3));
      });
    }
  }
}

class _ObservedIOClient extends http.BaseClient {
  _ObservedIOClient(this.readingBody);
  final Completer<void> readingBody;
  final _delegate = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _delegate.send(request);
    return http.StreamedResponse(
      response.stream.map((chunk) {
        if (!readingBody.isCompleted) readingBody.complete();
        return chunk;
      }),
      response.statusCode,
      headers: response.headers,
      contentLength: response.contentLength,
    );
  }

  @override
  void close() => _delegate.close();
}
