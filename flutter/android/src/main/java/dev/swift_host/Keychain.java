package dev.swift_host;

import android.app.KeyguardManager;
import android.content.Context;
import android.os.UserManager;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import androidx.annotation.Keep;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.StandardCopyOption;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyStore;
import java.security.PublicKey;
import java.security.Signature;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.X509EncodedKeySpec;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;

import javax.crypto.AEADBadTagException;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Android implementation of Security's generic passwords and public-key verification. */
@Keep
final class Keychain {
  private static final int ADD = 1, COPY = 2, UPDATE = 3, DELETE = 4, IMPORT = 5, VERIFY = 6;
  private static final int DATA = 1, ATTRIBUTES = 2, ALL = 4;
  private static final int P256 = 1, RSA = 2;
  private static final int OK = 0, PARAM = -50, UNAVAILABLE = -25291, AUTH_FAILED = -25293;
  private static final int DUPLICATE = -25299, NOT_FOUND = -25300, LOCKED = -25308, DECODE = -26275;

  private static final String ALIAS = "dev.swift_host.security.generic-passwords";
  private static final String TRANSFORM = "AES/GCM/NoPadding";
  private static final byte[] FORMAT = "SwiftHost Keychain 1".getBytes(StandardCharsets.US_ASCII);
  private static final int NONCE_BYTES = 12;

  private static final class Query {
    final String service;
    final String account;
    final String accessible;

    Query(String service, String account, String accessible) {
      this.service = service;
      this.account = account;
      this.accessible = accessible;
    }

    static Query read(DataInputStream in) throws IOException {
      return new Query(string(in), string(in), string(in));
    }

    boolean matches(Item item) {
      return (service == null || service.equals(item.service))
          && (account == null || account.equals(item.account))
          && (accessible == null || accessible.equals(item.accessible));
    }
  }

  private static final class Item {
    final String service;
    final String account;
    final String accessible;
    final byte[] value;

    Item(String service, String account, String accessible, byte[] value) {
      this.service = service;
      this.account = account;
      this.accessible = accessible;
      this.value = value;
    }

    static Item read(DataInputStream in) throws IOException {
      return new Item(string(in), string(in), string(in), field(in));
    }

    static Item add(Query query, byte[] value) {
      return new Item(or(query.service, ""), or(query.account, ""), or(query.accessible, "unlocked"), value);
    }

    Item change(Query attributes, byte[] data) {
      return new Item(or(attributes.service, service), or(attributes.account, account),
          or(attributes.accessible, accessible), data == null ? value : data);
    }

    List<String> identity() { return Arrays.asList(service, account); }

    boolean needsUnlockedDevice() { return accessible.equals("unlocked") || accessible.equals("unlocked-local"); }
  }

  private static String or(String value, String fallback) { return value == null ? fallback : value; }

  /** Uses a process monitor and an OS file lock so all read/modify/write operations are serialized. */
  private static synchronized byte[] items(int operation, int flags, DataInputStream input)
      throws IOException, GeneralSecurityException {
    Query query = Query.read(input);
    Query changes = operation == UPDATE ? Query.read(input) : null;
    byte[] value = operation == ADD || operation == UPDATE ? field(input) : null;
    if (input.available() != 0 || (operation == ADD && value == null)) return response(PARAM);

    Context context = SystemServices.context;
    if (context == null || context.isDeviceProtectedStorage()) return response(UNAVAILABLE);
    UserManager users = context.getSystemService(UserManager.class);
    if (users == null || !users.isUserUnlocked()) return response(LOCKED);
    File folder = context.getNoBackupFilesDir();
    if (folder == null || !folder.isDirectory()) return response(UNAVAILABLE);
    File file = new File(folder, "swift-host-keychain");
    try (RandomAccessFile lock = new RandomAccessFile(new File(folder, "swift-host-keychain.lock"), "rw");
         FileLock ignored = lock.getChannel().lock()) {
      ArrayList<Item> items = read(file);
      if (operation == ADD) {
        Item item = Item.add(query, value);
        if (items.stream().anyMatch(existing -> existing.identity().equals(item.identity()))) return response(DUPLICATE);
        if (locked(context, item)) return response(LOCKED);
        items.add(item);
        write(file, items);
        return results(Collections.singletonList(item), flags);
      }

      ArrayList<Item> matched = new ArrayList<>();
      ArrayList<Item> next = new ArrayList<>();
      for (Item item : items) {
        if (!query.matches(item)) {
          next.add(item);
          continue;
        }
        if (locked(context, item)) return response(LOCKED);
        matched.add(item);
        if (operation == COPY && (flags & ALL) == 0) break;
        if (operation == UPDATE) {
          Item updated = item.change(changes, value);
          if (locked(context, updated)) return response(LOCKED);
          next.add(updated);
        }
      }
      if (matched.isEmpty()) return response(NOT_FOUND);
      if (operation == COPY) return results(matched, flags);
      if (operation == UPDATE) {
        HashSet<List<String>> used = new HashSet<>();
        for (Item item : next) if (!used.add(item.identity())) return response(DUPLICATE);
      }
      write(file, next);
      return response(OK);
    }
  }

  private static boolean locked(Context context, Item item) {
    if (!item.needsUnlockedDevice()) return false;
    KeyguardManager keyguard = context.getSystemService(KeyguardManager.class);
    return keyguard == null || keyguard.isDeviceLocked();
  }

  private static SecretKey key(boolean create) throws GeneralSecurityException, IOException {
    KeyStore store = KeyStore.getInstance("AndroidKeyStore");
    store.load(null);
    SecretKey exists = (SecretKey) store.getKey(ALIAS, null);
    if (exists != null) return exists;
    if (!create) throw new GeneralSecurityException("Keychain key missing");
    KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
    generator.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
        .setKeySize(256)
        .build());
    return generator.generateKey();
  }

  private static ArrayList<Item> read(File file) throws IOException, GeneralSecurityException {
    byte[] sealed;
    try {
      sealed = Files.readAllBytes(file.toPath());
    } catch (NoSuchFileException error) {
      return new ArrayList<>();
    }
    if (sealed.length < NONCE_BYTES + 16) throw new AEADBadTagException("Incomplete vault");
    Cipher cipher = Cipher.getInstance(TRANSFORM);
    cipher.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, sealed, 0, NONCE_BYTES));
    cipher.updateAAD(FORMAT);
    byte[] plain = cipher.doFinal(sealed, NONCE_BYTES, sealed.length - NONCE_BYTES);
    try (DataInputStream input = new DataInputStream(new ByteArrayInputStream(plain))) {
      ArrayList<Item> items = new ArrayList<>();
      while (input.available() != 0) {
        Item item = Item.read(input);
        if (item.service == null || item.account == null || item.accessible == null || item.value == null) {
          throw new AEADBadTagException("Invalid vault record");
        }
        items.add(item);
      }
      return items;
    } finally {
      Arrays.fill(plain, (byte) 0);
    }
  }

  private static void write(File file, List<Item> items) throws IOException, GeneralSecurityException {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    DataOutputStream out = new DataOutputStream(bytes);
    for (Item item : items) {
      write(out, item.service);
      write(out, item.account);
      write(out, item.accessible);
      write(out, item.value);
    }
    Cipher cipher = Cipher.getInstance(TRANSFORM);
    cipher.init(Cipher.ENCRYPT_MODE, key(true));
    cipher.updateAAD(FORMAT);
    byte[] plain = bytes.toByteArray();
    byte[] sealed;
    try {
      sealed = cipher.doFinal(plain);
    } finally {
      Arrays.fill(plain, (byte) 0);
    }
    byte[] nonce = cipher.getIV();
    if (nonce.length != NONCE_BYTES) throw new GeneralSecurityException("Unexpected vault nonce length");
    // This temporary file is in the same directory, and holds ciphertext only.
    File temporary = new File(file.getPath() + ".new");
    try {
      try (FileOutputStream stream = new FileOutputStream(temporary)) {
        stream.write(nonce);
        stream.write(sealed);
        stream.getFD().sync();
      }
      Files.move(temporary.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
    } finally {
      Files.deleteIfExists(temporary.toPath());
    }
  }

  private static byte[] response(int status) {
    return new byte[] {(byte) (status >>> 24), (byte) (status >>> 16), (byte) (status >>> 8), (byte) status};
  }

  private static byte[] results(List<Item> items, int flags) throws IOException {
    if ((flags & (DATA | ATTRIBUTES)) == 0) return response(OK);
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    DataOutputStream out = new DataOutputStream(bytes);
    out.writeInt(OK);
    for (Item item : items) {
      if ((flags & ATTRIBUTES) != 0) {
        write(out, item.service);
        write(out, item.account);
        write(out, item.accessible);
      }
      if ((flags & DATA) != 0) write(out, item.value);
    }
    return bytes.toByteArray();
  }

  private static String string(DataInputStream in) throws IOException {
    byte[] bytes = field(in);
    return bytes == null ? null : new String(bytes, StandardCharsets.UTF_8);
  }

  private static byte[] field(DataInputStream in) throws IOException {
    int size = in.readInt();
    if (size == -1) return null;
    if (size < 0 || size > in.available()) throw new IOException("Invalid security field length");
    byte[] bytes = new byte[size];
    in.readFully(bytes);
    return bytes;
  }

  private static void write(DataOutputStream out, String value) throws IOException {
    write(out, value.getBytes(StandardCharsets.UTF_8));
  }

  private static void write(DataOutputStream out, byte[] value) throws IOException {
    out.writeInt(value.length);
    out.write(value);
  }

  // SubjectPublicKeyInfo AlgorithmIdentifiers for ecPublicKey/prime256v1 and rsaEncryption.
  private static final byte[] EC_ALGORITHM = {
      0x30, 0x13, 0x06, 0x07, 0x2a, (byte) 0x86, 0x48, (byte) 0xce, 0x3d, 0x02, 0x01,
      0x06, 0x08, 0x2a, (byte) 0x86, 0x48, (byte) 0xce, 0x3d, 0x03, 0x01, 0x07};
  private static final byte[] RSA_ALGORITHM = {
      0x30, 0x0d, 0x06, 0x09, 0x2a, (byte) 0x86, 0x48, (byte) 0x86, (byte) 0xf7,
      0x0d, 0x01, 0x01, 0x01, 0x05, 0x00};

  private static byte[] der(int tag, byte[]... parts) throws IOException {
    int length = 0;
    for (byte[] part : parts) length += part.length;
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    out.write(tag);
    if (length < 128) {
      out.write(length);
    } else {
      int bytes = (Integer.SIZE - Integer.numberOfLeadingZeros(length) + 7) / 8;
      out.write(0x80 | bytes);
      for (int shift = (bytes - 1) * 8; shift >= 0; shift -= 8) out.write(length >>> shift);
    }
    for (byte[] part : parts) out.write(part);
    return out.toByteArray();
  }

  private static byte[] publicKey(int operation, int type, DataInputStream input) throws IOException {
    if (type != P256 && type != RSA) return response(PARAM);
    byte[] external = field(input);
    byte[] expectedSize = field(input);
    if (external == null || expectedSize == null || expectedSize.length != Integer.BYTES) return response(PARAM);
    int bits = new DataInputStream(new ByteArrayInputStream(expectedSize)).readInt();
    try {
      if (type == P256 && (external.length != 65 || external[0] != 4)) return response(DECODE);
      byte[] spki = der(0x30, type == P256 ? EC_ALGORITHM : RSA_ALGORITHM, der(0x03, new byte[] {0}, external));
      PublicKey key = KeyFactory.getInstance(type == P256 ? "EC" : "RSA").generatePublic(new X509EncodedKeySpec(spki));
      int actualBits = type == P256 ? 256 : ((RSAPublicKey) key).getModulus().bitLength();
      if (bits != 0 && bits != actualBits) return response(PARAM);
      if (operation == IMPORT) return response(input.available() == 0 ? OK : PARAM);
      byte[] message = field(input);
      byte[] signed = field(input);
      if (message == null || signed == null || input.available() != 0) return response(PARAM);
      Signature signature = Signature.getInstance(type == P256 ? "SHA256withECDSA" : "SHA256withRSA");
      signature.initVerify(key);
      signature.update(message);
      return response(signature.verify(signed) ? OK : AUTH_FAILED);
    } catch (GeneralSecurityException error) {
      return response(operation == IMPORT ? DECODE : AUTH_FAILED);
    }
  }

  @Keep
  private static byte[] call(int operation, int flags, byte[] request) {
    try (DataInputStream input = new DataInputStream(new ByteArrayInputStream(request))) {
      return switch (operation) {
        case ADD, COPY, UPDATE, DELETE -> items(operation, flags, input);
        case IMPORT, VERIFY -> publicKey(operation, flags, input);
        default -> response(PARAM);
      };
    } catch (AEADBadTagException error) {
      return response(DECODE);
    } catch (IOException | GeneralSecurityException | RuntimeException error) {
      // Provider errors can contain app data. Return a status without logging exception text.
      return response(UNAVAILABLE);
    }
  }
}
