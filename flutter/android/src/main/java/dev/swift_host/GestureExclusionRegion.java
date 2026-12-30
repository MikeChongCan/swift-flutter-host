package dev.swift_host;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;

/** The usable part of Android's physical back-gesture strips, in view pixels. */
final class GestureExclusionRegion {
  record Box(int left, int top, int right, int bottom) {
    boolean isEmpty() { return left >= right || top >= bottom; }

    Box intersect(Box other) {
      return new Box(Math.max(left, other.left), Math.max(top, other.top),
          Math.min(right, other.right), Math.min(bottom, other.bottom));
    }
  }

  record Insets(int left, int top, int right, int bottom) {}
  record Result(List<Box> rects, boolean exceedsBudget) {}

  static Result clip(List<Box> requested, Box window, Box visible,
                     Insets system, Insets mandatory, int verticalBudget) {
    int top = window.top + mandatory.top;
    int bottom = window.bottom - mandatory.bottom;
    Box left = new Box(window.left + mandatory.left, top, window.left + system.left, bottom);
    Box right = new Box(window.right - system.right, top, window.right - mandatory.right, bottom);
    List<Box> leftRects = intersect(requested, visible.intersect(left));
    List<Box> rightRects = intersect(requested, visible.intersect(right));
    boolean over = height(leftRects) > verticalBudget || height(rightRects) > verticalBudget;
    leftRects.addAll(rightRects);
    return new Result(leftRects, over);
  }

  private static List<Box> intersect(List<Box> requested, Box strip) {
    List<Box> result = new ArrayList<>();
    if (!strip.isEmpty()) {
      for (Box box : requested) {
        Box clipped = box.intersect(strip);
        if (!clipped.isEmpty()) result.add(clipped);
      }
    }
    return result;
  }

  private static int height(List<Box> rects) {
    rects.sort(Comparator.comparingInt(Box::top));
    int height = 0, bottom = Integer.MIN_VALUE;
    for (Box box : rects) {
      height += Math.max(0, box.bottom - Math.max(bottom, box.top));
      bottom = Math.max(bottom, box.bottom);
    }
    return height;
  }
}
