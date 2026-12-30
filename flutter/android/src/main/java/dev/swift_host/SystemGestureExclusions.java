package dev.swift_host;

import android.app.Activity;
import android.graphics.Insets;
import android.graphics.Rect;
import android.os.Build;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewParent;
import android.view.WindowInsets;
import androidx.annotation.RequiresApi;
import io.flutter.embedding.android.FlutterView;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Applies the current SwiftUI exclusion region to the Flutter view Android hit-tests. */
final class SystemGestureExclusions implements FlutterUiDisplayListener, View.OnAttachStateChangeListener {
  private final FlutterEngine engine;
  private final MethodChannel channel;
  private Activity activity;
  private FlutterView appliedView;
  private List<Rect> previous;
  private List<Rect> applied;
  private boolean requested;

  SystemGestureExclusions(FlutterPluginBinding binding) {
    engine = binding.getFlutterEngine();
    channel = new MethodChannel(binding.getBinaryMessenger(), "dev.swift_host/system_gestures");
    channel.setMethodCallHandler((call, result) -> {
      switch (call.method) {
        case "update":
          requested = true;
          try {
            result.success(update(call.arguments()));
          } catch (RuntimeException error) {
            clear();
            result.error("exclusion", error.getMessage(), null);
          }
          break;
        case "clear":
          requested = false;
          clear();
          result.success(null);
          break;
        default: result.notImplemented();
      }
    });
    engine.getRenderer().addIsDisplayingFlutterUiListener(this);
  }

  void attach(Activity next) {
    activity = next;
    // FlutterActivity can attach plugins before creating the FlutterView.
    next.getWindow().getDecorView().post(() -> {
      if (activity == next) invalidate();
    });
  }

  void detach() {
    clear();
    activity = null;
  }

  void dispose() {
    detach();
    engine.getRenderer().removeIsDisplayingFlutterUiListener(this);
    channel.setMethodCallHandler(null);
  }

  private void invalidate() { if (requested) channel.invokeMethod("invalidate", null); }

  @Override public void onFlutterUiDisplayed() { if (activity != null) invalidate(); }
  @Override public void onFlutterUiNoLongerDisplayed() { clear(); }
  @Override public void onViewAttachedToWindow(View view) {}
  @Override public void onViewDetachedFromWindow(View view) { if (view == appliedView) clear(); }

  private Map<String, Object> update(List<List<Integer>> requested) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return reply(Collections.emptyList(), "Android Back gesture exclusion requires Android 10 or later");
    if (activity == null) return reply(Collections.emptyList(), "Android gesture exclusion needs a Flutter Activity");
    return updateApi29(requested);
  }

  @RequiresApi(Build.VERSION_CODES.Q)
  private Map<String, Object> updateApi29(List<List<Integer>> requested) {
    View decor = activity.getWindow().getDecorView();
    List<FlutterView> matched = new ArrayList<>();
    findViews(decor, matched);
    if (matched.size() != 1) {
      clear();
      return reply(Collections.emptyList(), "Android gesture exclusion needs one FlutterView attached to this engine");
    }
    FlutterView view = matched.get(0);
    Rect visible = new Rect();
    WindowInsets insets = view.getRootWindowInsets();
    if (requested.isEmpty() || !view.isShown() || !view.getLocalVisibleRect(visible) || insets == null) {
      clear();
      return reply(Collections.emptyList(), null);
    }

    int[] windowPosition = new int[2], viewPosition = new int[2];
    decor.getLocationInWindow(windowPosition);
    view.getLocationInWindow(viewPosition);
    if (windowPosition[0] != viewPosition[0] || decor.getWidth() != view.getWidth() || !isTranslated(view, decor)) {
      clear();
      return reply(Collections.emptyList(), "Android gesture exclusion needs an unscaled FlutterView spanning the window width");
    }
    int x = windowPosition[0] - viewPosition[0], y = windowPosition[1] - viewPosition[1];
    GestureExclusionRegion.Box window = new GestureExclusionRegion.Box(x, y, x + decor.getWidth(), y + decor.getHeight());
    List<GestureExclusionRegion.Box> wanted = new ArrayList<>();
    for (List<Integer> rect : requested) {
      wanted.add(new GestureExclusionRegion.Box(rect.get(0), rect.get(1), rect.get(2), rect.get(3)));
    }
    GestureExclusionRegion.Result usable = Api29.clip(wanted, box(visible), window, insets,
        Math.round(200 * view.getResources().getDisplayMetrics().density));
    List<Rect> rects = new ArrayList<>();
    for (GestureExclusionRegion.Box box : usable.rects()) {
      rects.add(new Rect(box.left(), box.top(), box.right(), box.bottom()));
    }
    apply(view, rects);
    return reply(rects, usable.exceedsBudget() ? "Android may limit gesture exclusion to 200dp along each Back edge" : null);
  }

  private static Map<String, Object> reply(List<Rect> rects, String reason) {
    List<List<Integer>> values = new ArrayList<>();
    for (Rect rect : rects) values.add(Arrays.asList(rect.left, rect.top, rect.right, rect.bottom));
    Map<String, Object> response = new HashMap<>();
    response.put("rects", values);
    if (reason != null) response.put("reason", reason);
    return response;
  }

  private void findViews(View candidate, List<FlutterView> matched) {
    if (candidate instanceof FlutterView view && view.getAttachedFlutterEngine() == engine) {
      matched.add(view);
    } else if (candidate instanceof ViewGroup group) {
      for (int i = 0; i < group.getChildCount(); i++) findViews(group.getChildAt(i), matched);
    }
  }

  private static boolean isTranslated(View view, View decor) {
    for (View child = view; child != decor;) {
      if (child.getScaleX() != 1 || child.getScaleY() != 1 ||
          child.getRotation() != 0 || child.getRotationX() != 0 || child.getRotationY() != 0) return false;
      ViewParent parent = child.getParent();
      if (!(parent instanceof View)) return false;
      child = (View) parent;
    }
    return true;
  }

  private static GestureExclusionRegion.Box box(Rect rect) {
    return new GestureExclusionRegion.Box(rect.left, rect.top, rect.right, rect.bottom);
  }

  @RequiresApi(Build.VERSION_CODES.Q)
  private void apply(FlutterView view, List<Rect> rects) {
    if (appliedView != view || rects.isEmpty()) clear();
    if (rects.isEmpty()) return;
    List<Rect> current = Api29.exclusions(view);
    if (appliedView == null) {
      appliedView = view;
      view.addOnAttachStateChangeListener(this);
    }
    if (!current.equals(applied)) previous = new ArrayList<>(current);
    List<Rect> next = new ArrayList<>(previous);
    for (Rect rect : rects) {
      if (!next.contains(rect)) next.add(rect);
    }
    if (!next.equals(current)) Api29.setExclusions(view, next);
    applied = next;
  }

  private void clear() {
    if (appliedView == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return;
    // Respect an independent host update made after we applied our region.
    if (Api29.exclusions(appliedView).equals(applied)) {
      Api29.setExclusions(appliedView, previous);
    }
    appliedView.removeOnAttachStateChangeListener(this);
    appliedView = null;
    previous = applied = null;
  }

  @RequiresApi(Build.VERSION_CODES.Q)
  private static final class Api29 {
    static GestureExclusionRegion.Result clip(List<GestureExclusionRegion.Box> requested, GestureExclusionRegion.Box visible,
                                             GestureExclusionRegion.Box window, WindowInsets insets, int limit) {
      return GestureExclusionRegion.clip(requested, window, visible, toInsets(insets.getSystemGestureInsets()),
          toInsets(insets.getMandatorySystemGestureInsets()), limit);
    }

    private static GestureExclusionRegion.Insets toInsets(Insets insets) {
      return new GestureExclusionRegion.Insets(insets.left, insets.top, insets.right, insets.bottom);
    }

    static List<Rect> exclusions(FlutterView view) { return view.getSystemGestureExclusionRects(); }
    static void setExclusions(FlutterView view, List<Rect> rects) { view.setSystemGestureExclusionRects(rects); }
  }
}
