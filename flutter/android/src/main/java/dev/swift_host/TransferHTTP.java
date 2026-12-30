package dev.swift_host;

import org.json.JSONException;
import org.json.JSONObject;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;
import java.util.Iterator;
import java.util.List;
import java.util.Arrays;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** HTTP policy shared by the worker and its host-side transport check. */
final class TransferHTTP {
  static final long LIMIT = 256L * 1024 * 1024;
  private static final long UPLOAD_REPLY_LIMIT = 8L * 1024 * 1024;
  private static final long CHECKPOINT_BYTES = 256 * 1024;
  private static final Pattern RANGE = Pattern.compile("bytes (\\d+)-(\\d+)/(\\d+)");
  private static final List<String> TRANSPORT_HEADERS = Arrays.asList(
      "host", "connection", "content-length", "transfer-encoding", "range", "if-range",
      "accept-encoding", "proxy-authorization");

  interface Observer {
    HttpURLConnection open(URL address) throws IOException;
    void check() throws IOException;
    void progress(JSONObject response, long count, long expected) throws IOException, JSONException;
  }

  static final class Refused extends IOException {
    final int code;
    Refused(int code, String reason) { super(reason); this.code = code; }
  }

  static URL address(String source) throws IOException {
    try {
      if (source.length() > 8192) throw new Refused(-1000, "transfer address is too long");
      URI uri = new URI(source);
      if ((!"https".equalsIgnoreCase(uri.getScheme()) && !"http".equalsIgnoreCase(uri.getScheme()))
          || uri.getHost() == null || uri.getRawUserInfo() != null || uri.getRawFragment() != null) {
        throw new Refused(-1002, "unsupported transfer address");
      }
      return uri.toURL();
    } catch (URISyntaxException error) {
      throw new Refused(-1000, "invalid transfer address");
    }
  }

  static boolean sameOrigin(URL a, URL b) {
    return a.getProtocol().equalsIgnoreCase(b.getProtocol()) && a.getHost().equalsIgnoreCase(b.getHost())
        && (a.getPort() < 0 ? a.getDefaultPort() : a.getPort())
           == (b.getPort() < 0 ? b.getDefaultPort() : b.getPort());
  }

  static void validate(JSONObject request, boolean uploading) throws IOException, JSONException {
    address(request.getString("url"));
    String method = request.getString("method");
    if (uploading ? !(method.equals("POST") || method.equals("PUT") || method.equals("DELETE") || method.equals("OPTIONS"))
                  : !(method.equals("GET") || method.equals("HEAD"))) {
      throw new Refused(-1002, "unsupported background transfer method");
    }
    JSONObject headers = request.getJSONObject("headers");
    if (headers.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 32 * 1024) {
      throw new Refused(-1000, "request headers exceed the background transfer limit");
    }
    for (Iterator<String> keys = headers.keys(); keys.hasNext();) {
      String key = keys.next();
      String value = headers.getString(key);
      if (!key.matches("[!#$%&'*+.^_`|~0-9A-Za-z-]+") || value.chars().anyMatch(c -> c < 32 && c != 9 || c == 127)) {
        throw new Refused(-1000, "invalid transfer header");
      }
      if (TRANSPORT_HEADERS.contains(key.toLowerCase(java.util.Locale.ROOT))) {
        throw new Refused(-1002, "header is controlled by the background transport");
      }
    }
  }

  private static JSONObject response(HttpURLConnection connection, URL url, int status, long length)
      throws IOException, JSONException {
    JSONObject headers = new JSONObject();
    for (Map.Entry<String, List<String>> field : connection.getHeaderFields().entrySet()) {
      if (field.getKey() != null) headers.put(field.getKey(), String.join(", ", field.getValue()));
    }
    if (headers.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 32 * 1024) {
      throw new Refused(-1011, "response headers exceed the background transfer limit");
    }
    return new JSONObject().put("url", url.toExternalForm()).put("status", status).put("headers", headers)
        .put("length", length).put("etag", connection.getHeaderField("ETag"))
        .put("encoding", connection.getHeaderField("Content-Encoding"));
  }

  private static boolean strong(String etag) {
    return etag != null && etag.length() >= 2 && etag.startsWith("\"") && etag.endsWith("\"");
  }

  private static long length(HttpURLConnection connection) throws IOException {
    String value = connection.getHeaderField("Content-Length");
    if (value == null) return -1;
    try {
      long result = Long.parseLong(value);
      if (result >= 0) return result;
    } catch (NumberFormatException ignored) {}
    throw new Refused(-1011, "invalid transfer content length");
  }

  private static long validatedLength(HttpURLConnection connection, String tag, long offset, long total)
      throws IOException {
    Matcher range = RANGE.matcher(connection.getHeaderField("Content-Range") == null
        ? "" : connection.getHeaderField("Content-Range"));
    if (!range.matches() || !tag.equals(connection.getHeaderField("ETag"))
        || !identity(connection.getHeaderField("Content-Encoding"))) return -1;
    try {
      long first = Long.parseLong(range.group(1));
      long last = Long.parseLong(range.group(2));
      long size = Long.parseLong(range.group(3));
      long length = length(connection);
      return first == offset && size == total && last == size - 1
          && (length == -1 || length == size - first) ? size : -1;
    } catch (NumberFormatException error) { return -1; }
  }

  private static boolean identity(String encoding) {
    return encoding == null || encoding.isEmpty() || encoding.equalsIgnoreCase("identity");
  }

  private static boolean redirect(int status) {
    return status == 301 || status == 302 || status == 303 || status == 307 || status == 308;
  }

  static JSONObject transfer(JSONObject request, File upload, File partial, JSONObject previous,
                             long checkpoint, Observer observer) throws IOException, JSONException {
    URL first = address(request.getString("url"));
    URL url = first;
    String method = request.getString("method");
    JSONObject headers = request.getJSONObject("headers");
    long expected = previous == null ? -1 : previous.optLong("length", -1);
    String tag = previous == null ? null : previous.optString("etag", null);
    long offset = upload == null && previous != null && strong(tag)
        && identity(previous.optString("encoding", null)) && checkpoint < expected
        ? Math.min(checkpoint, partial.length()) : 0;
    long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(request.getLong("attemptTimeout"));
    int timeout = request.getInt("timeout");
    int hops = 0;

    for (;;) {
      check(observer, deadline);
      boolean ranged = offset > 0 && url.toExternalForm().equals(previous.optString("url"));
      HttpURLConnection connection = observer.open(url);
      try {
        connection.setConnectTimeout(timeout);
        connection.setReadTimeout(timeout);
        connection.setInstanceFollowRedirects(false);
        connection.setUseCaches(false);
        connection.setRequestMethod(method);
        for (Iterator<String> keys = headers.keys(); keys.hasNext();) {
          String key = keys.next();
          connection.setRequestProperty(key, headers.getString(key));
        }
        connection.setRequestProperty("Accept-Encoding", "identity");
        if (ranged) {
          connection.setRequestProperty("Range", "bytes=" + offset + "-");
          connection.setRequestProperty("If-Range", tag);
        }
        if (upload != null) send(observer, deadline, connection, upload);
        int status = connection.getResponseCode();
        if (status < 100) throw new Refused(-1011, "missing transfer HTTP response");
        if (redirect(status)) {
          String location = connection.getHeaderField("Location");
          if (upload != null || location == null || ++hops > 5) {
            throw new Refused(-1007, "background transfer redirect is not allowed");
          }
          URL target = address(new URL(url, location).toExternalForm());
          if (!sameOrigin(first, target)) throw new Refused(-1007, "cross-origin background transfer redirect");
          url = target;
          continue;
        }
        if (status == 401 || status == 407) {
          throw new Refused(-1013, "background transfer requires live authentication");
        }
        long total = method.equals("HEAD") || status == 204 || status == 304 ? 0 : length(connection);
        if (ranged && status == 206) {
          total = validatedLength(connection, tag, offset, expected);
          if (total < 0) { offset = 0; url = first; hops = 0; continue; }
        } else {
          if (ranged && status == 416) { offset = 0; url = first; hops = 0; continue; }
          if (status == 206) throw new Refused(-1011, "unsolicited background partial response");
          offset = 0;
        }
        long limit = upload == null ? LIMIT : UPLOAD_REPLY_LIMIT;
        if (total > limit) throw new Refused(-1103, "background transfer exceeds byte limit");
        JSONObject received = ranged && status == 206 ? previous : response(connection, url, status, total);
        receive(observer, deadline, connection, partial, offset, total, limit, received, upload != null);
        return received;
      } finally {
        connection.disconnect();
      }
    }
  }

  private static void check(Observer observer, long deadline) throws IOException {
    observer.check();
    if (System.nanoTime() - deadline >= 0) throw new SocketTimeoutException("background attempt deadline");
  }

  private static void send(Observer observer, long deadline, HttpURLConnection connection, File upload)
      throws IOException, JSONException {
    long size = upload.length();
    connection.setDoOutput(true);
    connection.setFixedLengthStreamingMode(size);
    check(observer, deadline);
    observer.progress(null, 0, size);
    try (InputStream input = new FileInputStream(upload); OutputStream output = connection.getOutputStream()) {
      byte[] bytes = new byte[32 * 1024];
      long sent = 0;
      for (int n; (n = input.read(bytes)) != -1;) {
        check(observer, deadline);
        output.write(bytes, 0, n);
        sent += n;
        observer.progress(null, sent, size);
      }
    }
  }

  private static void receive(Observer observer, long deadline, HttpURLConnection connection, File partial,
                              long offset, long total, long limit, JSONObject response, boolean uploading)
      throws IOException, JSONException {
    try (RandomAccessFile file = new RandomAccessFile(partial, "rw")) { file.setLength(offset); }
    if (!uploading) observer.progress(response, offset, total);
    try (InputStream input = total == 0 ? null : (connection.getResponseCode() >= 400
             ? connection.getErrorStream() : connection.getInputStream());
         FileOutputStream output = new FileOutputStream(partial, true)) {
      byte[] bytes = new byte[32 * 1024];
      long written = offset, saved = offset;
      for (int n; input != null && (n = input.read(bytes)) != -1;) {
        check(observer, deadline);
        if (written > limit - n) throw new Refused(-1103, "background transfer exceeds byte limit");
        output.write(bytes, 0, n);
        written += n;
        if (!uploading && written - saved >= CHECKPOINT_BYTES) {
          output.getFD().sync();
          observer.progress(response, written, total);
          saved = written;
        }
      }
      if (total >= 0 && written != total) throw new IOException("incomplete background transfer");
      output.getFD().sync();
      if (!uploading) observer.progress(response, written, total);
    }
  }
}
