import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/storage.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';

void main() {
  const login = SmbLogin('nas', username: 'listener', password: 'test-value');

  test(
    'SMB sign-in stays in the request body on the selected streamer',
    () async {
      final requests = <RequestOptions>[];
      final dio = kalinkaHttpClient('http://streamer.test');
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: switch (request.path) {
                  '/server/storage/smb' => {
                    'hosts': {'nas': 'Server'},
                    'connected': ['smb://nas/Saved'],
                  },
                  '/server/storage/smb/list' => {
                    'shares': ['Music'],
                  },
                  '/server/storage/smb/connect' => {
                    'id': 'folder',
                    'name': 'Music',
                    'can_browse': true,
                  },
                  _ => throw StateError('Unexpected route'),
                },
              ),
            );
          },
        ),
      );
      final api = KalinkaPlayerProxyImpl(client: dio);
      final discovery = await api.smbHosts();
      expect(discovery.hosts, {'nas': 'Server'});
      expect(discovery.connected, {'smb://nas/Saved'});
      expect(await api.smbShares(login), ['Music']);
      expect((await api.connectSmb(login, 'Music')).canBrowse, isTrue);
      expect(requests.first.method, 'GET');
      for (final request in requests.skip(1)) {
        expect(request.method, 'POST');
        expect(request.uri.host, 'streamer.test');
        expect(request.uri.query, isEmpty);
        expect(request.followRedirects, isFalse);
        expect(request.data['username'], login.username);
        expect(request.data['password'], login.password);
      }
      expect(requests.last.data['path'], 'Music');
    },
  );

  test(
    'opening NFS is temporary and only adopting sets the startup policy',
    () async {
      final requests = <RequestOptions>[];
      final dio = kalinkaHttpClient('http://streamer.test');
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: {'id': 'volume', 'name': 'Music', 'can_browse': true},
              ),
            );
          },
        ),
      );
      final api = KalinkaPlayerProxyImpl(client: dio);
      final folder = await api.openNfs(
        const NfsTarget(host: 'nas', export: '/albums', version: '4'),
      );
      expect(requests.single.path, '/server/storage/shares/open');
      expect(requests.single.data, {
        'host': 'nas',
        'export': '/albums',
        'version': '4',
      });
      await api.adoptStorage(folder.id, mountAtStart: false);
      expect(requests.last.path, '/server/storage/adopt');
      expect(jsonDecode(requests.last.data), {
        'entity_id': 'volume',
        'mount_at_start': false,
      });
      await api.adoptStorage(folder.id);
      expect(jsonDecode(requests.last.data), {'entity_id': 'volume'});
    },
  );

  test(
    'a sign-in error cannot echo a password supplied in an error response',
    () async {
      final dio = Dio();
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.reject(
              DioException(
                requestOptions: request,
                response: Response(
                  requestOptions: request,
                  statusCode: 403,
                  data: {'detail': login.password},
                ),
              ),
            );
          },
        ),
      );
      final api = KalinkaPlayerProxyImpl(client: dio);
      await expectLater(
        api.connectSmb(login, 'Music'),
        throwsA(
          isA<SmbFailure>().having(
            (e) => e.message,
            'message',
            isNot(contains(login.password!)),
          ),
        ),
      );
    },
  );
}
