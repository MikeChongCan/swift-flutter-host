import 'dart:ffi';
import 'dart:io';

import 'gate.dart';

Future<void> httpPolicy() async {
  final check = gate.library.lookupFunction<Int32 Function(Int32), int Function(int)>('gate0_http_policy');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var origins = 0, targets = 0, targetAuthorization = 0;
  final requests = server.listen((request) async {
    final response = request.response;
    final authorized = request.headers.value(HttpHeaders.authorizationHeader) == 'Bearer test-only';
    switch (request.uri.path) {
      case '/policy-redirect':
        response.statusCode = authorized ? HttpStatus.found : HttpStatus.badRequest;
        if (authorized) origins++;
        response.headers.set(HttpHeaders.locationHeader, 'http://localhost:${server.port}/policy-target');
        response.write('moved');
      case '/policy-target':
        targets++;
        if (request.headers[HttpHeaders.authorizationHeader] != null) targetAuthorization++;
        response.write('reachable');
      case '/policy-response':
        response.write('must not be read');
      default:
        response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  });
  try {
    check(server.port);
    final elapsed = Stopwatch()..start();
    var result = check(0);
    while (result == 0 && elapsed.elapsed < const Duration(seconds: 12)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      result = check(0);
    }
    gate.check('http-policy', result == 1 && origins == 4 && targets == 1 && targetAuthorization == 0,
        'Swift=$result authorized-origins=$origins other-host=$targets other-host-authorization=$targetAuthorization');
  } finally {
    await server.close(force: true);
    await requests.cancel();
  }
}
