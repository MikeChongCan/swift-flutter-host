package dev.swift_host;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.hardware.biometrics.BiometricManager;
import android.hardware.biometrics.BiometricPrompt;
import android.os.Build;
import android.os.CancellationSignal;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Log;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import org.json.JSONObject;

/** Authenticates through the system prompt. No activity or result survives its engine. */
final class DeviceAuthentication {
  private static final int SUCCESS = 0, AUTHENTICATION_FAILED = -1, USER_CANCEL = -2, USER_FALLBACK = -3;
  private static final int SYSTEM_CANCEL = -4, PASSCODE_NOT_SET = -5, NOT_AVAILABLE = -6, NOT_ENROLLED = -7;
  private static final int LOCKOUT = -8, APP_CANCEL = -9, NOT_INTERACTIVE = -1004;
  private static final int BIOMETRICS = 1, DEVICE_OWNER = 2;
  private static final String LEGACY_KEY = "dev.swift_host.local_authentication";
  private static Request active;
  // A hot restart can reuse the same activity binding before a queued start runs.
  private static long session;
  private static int nextCredentialRequest;

  static byte[] call(String action, JSONObject options) throws Exception {
    switch (action) {
      case "auth.status": {
        Context context = SystemServices.context;
        return new JSONObject()
            .put("code", status(context, options.getInt("policy")))
            .put("biometry", biometry(context))
            .toString().getBytes(StandardCharsets.UTF_8);
      }
      case "auth.start": {
        ActivityPluginBinding binding = SwiftHostPlugin.activeActivity();
        long owner = session;
        Activities.main.post(() -> {
          if (owner == session) start(options, binding);
          else MediaBridge.event(options.optLong("id"), SYSTEM_CANCEL, null);
        });
        return new byte[0];
      }
      case "auth.cancel":
        Activities.main.post(() -> {
          if (active != null && active.id == options.optLong("id")) active.cancel(APP_CANCEL);
        });
        return new byte[0];
      default: return null;
    }
  }

  static void detach(ActivityPluginBinding owner) {
    if (active != null && active.binding == owner) active.cancel(SYSTEM_CANCEL);
  }

  static void endSession() {
    session++;
    if (active != null) active.cancel(SYSTEM_CANCEL);
  }

  @SuppressWarnings("deprecation")
  private static int status(Context context, int policy) {
    if (context == null || (policy != BIOMETRICS && policy != DEVICE_OWNER)) return NOT_AVAILABLE;
    KeyguardManager lock = context.getSystemService(KeyguardManager.class);
    boolean secure = lock != null && lock.isDeviceSecure();
    if (Build.VERSION.SDK_INT >= 30) {
      BiometricManager manager = context.getSystemService(BiometricManager.class);
      if (manager == null) return NOT_AVAILABLE;
      switch (manager.canAuthenticate(authenticators(policy))) {
        case BiometricManager.BIOMETRIC_SUCCESS: return SUCCESS;
        case BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED:
          return policy == DEVICE_OWNER && !secure ? PASSCODE_NOT_SET : NOT_ENROLLED;
        default: return NOT_AVAILABLE;
      }
    }
    if (policy == DEVICE_OWNER) return secure ? SUCCESS : PASSCODE_NOT_SET;
    // Android 9 and 10 expose these public methods. SDK 37 no longer
    // declares their class, even when shrinking an AAR built with SDK 36.
    Object fingerprint = context.getSystemService("fingerprint");
    if (fingerprint == null) return NOT_AVAILABLE;
    try {
      Class<?> type = fingerprint.getClass();
      if (!Boolean.TRUE.equals(type.getMethod("isHardwareDetected").invoke(fingerprint))) return NOT_AVAILABLE;
      return Boolean.TRUE.equals(type.getMethod("hasEnrolledFingerprints").invoke(fingerprint)) ? SUCCESS : NOT_ENROLLED;
    } catch (ReflectiveOperationException error) {
      Log.w("SwiftHost", "LocalAuthentication could not query the legacy fingerprint service");
      return NOT_AVAILABLE;
    }
  }

  private static int authenticators(int policy) {
    return BiometricManager.Authenticators.BIOMETRIC_STRONG |
        (policy == DEVICE_OWNER ? BiometricManager.Authenticators.DEVICE_CREDENTIAL : 0);
  }

  private static int biometry(Context context) {
    if (context == null) return 0;
    PackageManager packages = context.getPackageManager();
    if (packages.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)) return 1;
    if (Build.VERSION.SDK_INT >= 29 && packages.hasSystemFeature(PackageManager.FEATURE_FACE)) return 2;
    return 0;
  }

  private static void start(JSONObject options, ActivityPluginBinding binding) {
    long id = options.optLong("id");
    if (binding == null || active != null) {
      MediaBridge.event(id, NOT_INTERACTIVE, null);
      return;
    }
    if (binding != SwiftHostPlugin.activeActivity()) {
      MediaBridge.event(id, SYSTEM_CANCEL, null);
      return;
    }
    int policy = options.optInt("policy");
    int available;
    try {
      available = status(binding.getActivity(), policy);
    } catch (SecurityException e) {
      Log.w("SwiftHost", "LocalAuthentication requires USE_BIOMETRIC and the legacy fingerprint permission");
      available = NOT_AVAILABLE;
    }
    if (available != SUCCESS) {
      MediaBridge.event(id, available, null);
      return;
    }

    Request request = new Request(id, binding);
    active = request;
    try {
      request.show(policy, options.optString("reason"), options.optString("cancel"), options.optString("fallback"));
    } catch (Exception error) {
      Log.w("SwiftHost", "LocalAuthentication could not open the system prompt: " + error.getClass().getSimpleName());
      request.finish(NOT_AVAILABLE);
    }
  }

  private static final class Request implements PluginRegistry.ActivityResultListener {
    final long id;
    final ActivityPluginBinding binding;
    final CancellationSignal cancellation = new CancellationSignal();
    int credentialRequest;
    boolean usesKey;

    Request(long id, ActivityPluginBinding binding) {
      this.id = id;
      this.binding = binding;
    }

    @SuppressWarnings("deprecation")
    void show(int policy, String reason, String cancel, String fallback) throws Exception {
      Activity activity = binding.getActivity();
      if (policy == DEVICE_OWNER && (!cancel.isEmpty() || !fallback.isEmpty())) {
        Log.w("SwiftHost", "LocalAuthentication: Android supplies the buttons for device credentials");
      }
      if (Build.VERSION.SDK_INT < 30 && policy == DEVICE_OWNER) {
        KeyguardManager lock = activity.getSystemService(KeyguardManager.class);
        Intent screen = lock == null ? null : lock.createConfirmDeviceCredentialIntent(reason, null);
        if (screen == null) {
          finish(PASSCODE_NOT_SET);
          return;
        }
        credentialRequest = 0x4A00 | (++nextCredentialRequest & 255);
        binding.addActivityResultListener(this);
        activity.startActivityForResult(screen, credentialRequest);
        return;
      }

      BiometricPrompt.Builder prompt = new BiometricPrompt.Builder(activity).setTitle(reason);
      if (Build.VERSION.SDK_INT >= 30) prompt.setAllowedAuthenticators(authenticators(policy));
      if (policy == BIOMETRICS) {
        String label = !fallback.isEmpty() ? fallback : !cancel.isEmpty() ? cancel : activity.getString(android.R.string.cancel);
        prompt.setNegativeButton(label, activity.getMainExecutor(), (dialog, which) ->
            finish(fallback.isEmpty() ? USER_CANCEL : USER_FALLBACK));
      }

      BiometricPrompt.AuthenticationCallback callback = new BiometricPrompt.AuthenticationCallback() {
        @Override public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult result) {
          if (active != Request.this) return;
          if (usesKey) {
            try {
              BiometricPrompt.CryptoObject proof = result.getCryptoObject();
              if (proof == null || proof.getCipher() == null) {
                finish(AUTHENTICATION_FAILED);
                return;
              }
              proof.getCipher().doFinal(new byte[] {1});
            } catch (Exception error) {
              finish(AUTHENTICATION_FAILED);
              return;
            }
          }
          finish(SUCCESS);
        }

        @Override public void onAuthenticationError(int code, CharSequence message) {
          int result;
          switch (code) {
            case BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED: result = USER_CANCEL; break;
            case BiometricPrompt.BIOMETRIC_ERROR_CANCELED: result = SYSTEM_CANCEL; break;
            case BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT:
            case BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT: result = LOCKOUT; break;
            case BiometricPrompt.BIOMETRIC_ERROR_NO_BIOMETRICS: result = NOT_ENROLLED; break;
            case BiometricPrompt.BIOMETRIC_ERROR_NO_DEVICE_CREDENTIAL: result = PASSCODE_NOT_SET; break;
            case BiometricPrompt.BIOMETRIC_ERROR_HW_NOT_PRESENT:
            case BiometricPrompt.BIOMETRIC_ERROR_HW_UNAVAILABLE: result = NOT_AVAILABLE; break;
            default: result = AUTHENTICATION_FAILED; break;
          }
          finish(result);
        }
      };

      if (Build.VERSION.SDK_INT >= 30) {
        prompt.build().authenticate(cancellation, activity.getMainExecutor(), callback);
      } else {
        // A per-use AndroidKeyStore key obliges the legacy prompt to authenticate
        // with a strong biometric. The app receives no biometric data.
        usesKey = true;
        KeyGenerator key = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        key.init(new KeyGenParameterSpec.Builder(LEGACY_KEY, KeyProperties.PURPOSE_ENCRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_CBC)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_PKCS7)
            .setUserAuthenticationRequired(true).build());
        Cipher cipher = Cipher.getInstance("AES/CBC/PKCS7Padding");
        cipher.init(Cipher.ENCRYPT_MODE, key.generateKey());
        prompt.build().authenticate(new BiometricPrompt.CryptoObject(cipher), cancellation, activity.getMainExecutor(), callback);
      }
    }

    @Override public boolean onActivityResult(int request, int result, Intent data) {
      if (active != this || request != credentialRequest) return false;
      finish(result == Activity.RESULT_OK ? SUCCESS : USER_CANCEL);
      return true;
    }

    @SuppressWarnings("deprecation")
    void cancel(int result) {
      if (active != this) return;
      finish(result);
      if (credentialRequest != 0) binding.getActivity().finishActivity(credentialRequest);
      else cancellation.cancel();
    }

    void finish(int result) {
      if (active != this) return;
      active = null;
      if (credentialRequest != 0) binding.removeActivityResultListener(this);
      if (usesKey) {
        try {
          KeyStore keys = KeyStore.getInstance("AndroidKeyStore");
          keys.load(null);
          keys.deleteEntry(LEGACY_KEY);
        } catch (Exception error) {
          Log.w("SwiftHost", "LocalAuthentication could not remove its temporary key");
        }
      }
      MediaBridge.event(id, result, null);
    }
  }
}
