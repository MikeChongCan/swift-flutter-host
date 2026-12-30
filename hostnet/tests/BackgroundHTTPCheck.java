package dev.swift_host;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicInteger;

/** Tests the worker's HTTP transport against a real HTTP peer without Android or WorkManager. */
public final class BackgroundHTTPCheck {
  private static final byte[] BODY = "0123456789".getBytes(StandardCharsets.UTF_8);
  private static final AtomicInteger otherOrigin = new AtomicInteger();
  private static final AtomicInteger ranges = new AtomicInteger();
  private static final AtomicInteger puts = new AtomicInteger();

  private static void expect(boolean passed, String check) {
    if (!passed) throw new AssertionError(check);
    System.out.println("PASS " + check);
  }

  private static JSONObject request(String root, String path, String method) throws Exception {
    return new JSONObject().put("url", root + path).put("method", method)
        .put("timeout", 1000).put("attemptTimeout", 3000).put("headers", new JSONObject());
  }

  private static void reply(HttpExchange exchange, int status, byte[] data) throws IOException {
    try (exchange) {
      exchange.sendResponseHeaders(status, data.length);
      exchange.getResponseBody().write(data);
    }
  }

  private static void data(HttpExchange exchange) throws IOException {
    exchange.getResponseHeaders().set("ETag", "\"v1\"");
    if ("bytes=4-".equals(exchange.getRequestHeaders().getFirst("Range"))
        && "\"v1\"".equals(exchange.getRequestHeaders().getFirst("If-Range"))) {
      ranges.incrementAndGet();
      boolean validRange = exchange.getRequestURI().getPath().equals("/range");
      exchange.getResponseHeaders().set("Content-Range", validRange ? "bytes 4-9/10" : "bytes 5-9/10");
      reply(exchange, 206, Arrays.copyOfRange(BODY, 4, BODY.length));
    } else {
      reply(exchange, 200, BODY);
    }
  }

  private static final class Observer implements TransferHTTP.Observer {
    long last, total;
    @Override public HttpURLConnection open(URL url) throws IOException { return (HttpURLConnection) url.openConnection(); }
    @Override public void check() {}
    @Override public void progress(JSONObject response, long count, long expected) { last = count; total = expected; }
  }

  interface Checked { void run() throws Exception; }

  private static int error(Checked action) throws Exception {
    try { action.run(); return 0; }
    catch (TransferHTTP.Refused expected) { return expected.code; }
  }

  public static void main(String[] args) throws Exception {
    HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    HttpServer destination = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    server.createContext("/range", BackgroundHTTPCheck::data);
    server.createContext("/bad-range", BackgroundHTTPCheck::data);
    server.createContext("/other", exchange -> {
      exchange.getResponseHeaders().set("Location", "http://127.0.0.1:" + destination.getAddress().getPort() + "/target");
      reply(exchange, 302, BODY);
    });
    server.createContext("/limit", exchange -> {
      try (exchange) { exchange.sendResponseHeaders(200, TransferHTTP.LIMIT + 1); }
    });
    server.createContext("/upload", exchange -> {
      puts.incrementAndGet();
      byte[] bytes = exchange.getRequestBody().readAllBytes();
      reply(exchange, exchange.getRequestMethod().equals("POST") && Arrays.equals(bytes, BODY) ? 200 : 400, BODY);
    });
    destination.createContext("/target", exchange -> {
      otherOrigin.incrementAndGet();
      reply(exchange, 200, BODY);
    });
    server.start();
    destination.start();
    String first = "http://127.0.0.1:" + server.getAddress().getPort();
    File partial = File.createTempFile("transfer", ".part");
    File upload = File.createTempFile("transfer", ".stage");
    var observer = new Observer();
    try {
      for (String path : new String[]{"/range", "/bad-range"}) {
        Files.write(partial.toPath(), Arrays.copyOf(BODY, 4));
        JSONObject previous = new JSONObject().put("url", first + path).put("status", 200).put("length", 10).put("etag", "\"v1\"");
        var downloaded = TransferHTTP.transfer(request(first, path, "GET"), null, partial, previous, 4, observer);
        expect(downloaded.getInt("status") == 200 && Arrays.equals(BODY, Files.readAllBytes(partial.toPath()))
            && observer.last == 10 && observer.total == 10, path.substring(1) + " gets exactly the representation");
      }
      expect(ranges.get() == 2, "both requests asked to resume");
      JSONObject crossOrigin = request(first, "/other", "GET");
      crossOrigin.getJSONObject("headers").put("Authorization", "test-only");
      expect(error(() -> TransferHTTP.transfer(crossOrigin, null, partial, null, 0, observer)) == -1007
          && otherOrigin.get() == 0, "redirect refuses the other origin before connecting");
      expect(error(() -> TransferHTTP.transfer(request(first, "/limit", "GET"), null, partial, null, 0, observer)) == -1103,
          "content length above the byte limit fails");
      Files.write(upload.toPath(), BODY);
      var uploaded = TransferHTTP.transfer(request(first, "/upload", "POST"), upload, partial, null, 0, observer);
      expect(puts.get() == 1 && uploaded.getInt("status") == 200 && observer.last == 10 && observer.total == 10,
          "one file upload with actual byte progress");
      System.out.println("DONE 6/6");
    } finally {
      partial.delete();
      upload.delete();
      server.stop(0);
      destination.stop(0);
    }
  }
}
