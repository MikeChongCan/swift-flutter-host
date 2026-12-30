package dev.swift_host;

import android.security.NetworkSecurityPolicy;
import androidx.annotation.Keep;
import java.io.IOException;
import java.net.ConnectException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLHandshakeException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/** Android's TCP and system TLS transport for URLSession stream and WebSocket tasks. */
@Keep final class SessionSocket {
  private static final ScheduledThreadPoolExecutor timeouts = new ScheduledThreadPoolExecutor(1, work -> {
    Thread thread = new Thread(work, "URLSession socket timeout");
    thread.setDaemon(true);
    return thread;
  });
  static { timeouts.setRemoveOnCancelPolicy(true); }

  private final AtomicBoolean cancelled = new AtomicBoolean();
  private volatile Socket socket;

  @Keep int connect(byte[] name, int port, int timeout) {
    long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeout);
    IOException failure = new ConnectException("No address accepted the connection");
    try {
      for (InetAddress address : InetAddress.getAllByName(new String(name, StandardCharsets.UTF_8))) {
        long remaining = deadline - System.nanoTime();
        if (timeout > 0 && remaining <= 0) return -1001;
        Socket candidate = new Socket();
        socket = candidate;
        if (cancelled.get()) { candidate.close(); return -999; }
        try {
          candidate.connect(new InetSocketAddress(address, port),
              timeout == 0 ? 0 : (int)Math.max(1, TimeUnit.NANOSECONDS.toMillis(remaining)));
          candidate.setTcpNoDelay(true);
          return 0;
        } catch (IOException error) {
          failure = error;
          candidate.close();
        }
      }
      return code(failure);
    } catch (IOException error) { return code(error); }
    catch (IllegalArgumentException error) { return -1000; }
  }

  @Keep int secure(byte[] name, int port, int timeout) {
    try {
      String host = new String(name, StandardCharsets.UTF_8);
      SSLSocket upgraded = (SSLSocket) ((SSLSocketFactory) SSLSocketFactory.getDefault()).createSocket(socket, host, port, true);
      socket = upgraded;
      if (cancelled.get()) { upgraded.close(); return -999; }
      SSLParameters parameters = upgraded.getSSLParameters();
      parameters.setEndpointIdentificationAlgorithm("HTTPS");
      upgraded.setSSLParameters(parameters);
      upgraded.setSoTimeout(timeout);
      upgraded.startHandshake();
      return 0;
    } catch (IOException error) { return code(error); }
  }

  @Keep int read(byte[] bytes, int timeout) {
    try {
      socket.setSoTimeout(timeout);
      int length = socket.getInputStream().read(bytes);
      return length == -1 ? 0 : length;
    } catch (IOException error) { return code(error); }
  }

  @Keep int write(byte[] bytes, int timeout) {
    AtomicBoolean complete = new AtomicBoolean();
    var stop = timeout > 0 ? timeouts.schedule(() -> {
      if (complete.compareAndSet(false, true)) closeSocket();
    }, timeout, TimeUnit.MILLISECONDS) : null;
    int result;
    try {
      socket.getOutputStream().write(bytes);
      result = bytes.length;
    } catch (IOException error) { result = code(error); }
    if (stop != null) {
      if (!complete.compareAndSet(false, true)) return -1001;
      stop.cancel(false);
    }
    return result;
  }

  @Keep int halfClose(boolean writing) {
    try {
      if (writing) socket.shutdownOutput();
      else socket.shutdownInput();
      return 0;
    } catch (IOException error) { return code(error); }
  }

  @Keep void cancel() {
    cancelled.set(true);
    closeSocket();
  }

  private void closeSocket() {
    Socket running = socket;
    if (running != null) {
      try { running.close(); } catch (IOException ignored) {}
    }
  }

  @Keep static boolean permitsCleartext(byte[] name) {
    return NetworkSecurityPolicy.getInstance().isCleartextTrafficPermitted(new String(name, StandardCharsets.UTF_8));
  }

  private int code(IOException error) {
    if (cancelled.get()) return -999;
    if (error instanceof SocketTimeoutException) return -1001;
    if (error instanceof UnknownHostException) return -1003;
    if (error instanceof ConnectException) return -1004;
    if (error instanceof SSLHandshakeException) return -1202;
    if (error instanceof SSLException) return -1200;
    return -1005;
  }
}
