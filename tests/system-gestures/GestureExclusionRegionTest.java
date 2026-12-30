package dev.swift_host;

import java.util.List;
import dev.swift_host.GestureExclusionRegion.Box;
import dev.swift_host.GestureExclusionRegion.Insets;
import dev.swift_host.GestureExclusionRegion.Result;

public final class GestureExclusionRegionTest {
  private static void check(boolean condition, String description) {
    if (!condition) throw new AssertionError(description);
  }

  public static void main(String[] args) {
    Box window = new Box(0, -12, 160, 200);
    Box visible = new Box(4, 0, 154, 160);
    Insets system = new Insets(20, 32, 18, 40);
    Insets mandatory = new Insets(6, 22, 4, 32);
    Result clipped = GestureExclusionRegion.clip(List.of(new Box(-10, -15, 170, 175)), window, visible, system, mandatory, 151);
    check(clipped.rects().equals(List.of(new Box(6, 10, 20, 160), new Box(142, 10, 154, 160))), "physical sides and mandatory insets");
    check(!clipped.exceedsBudget(), "budgets are separate per side");
    Result overlap = GestureExclusionRegion.clip(List.of(new Box(6, 10, 20, 90), new Box(10, 20, 19, 160)),
        window, visible, system, mandatory, 150);
    check(!overlap.exceedsBudget(), "overlapping requests count their union");
    Result beyond = GestureExclusionRegion.clip(List.of(new Box(6, 10, 20, 90), new Box(10, 94, 19, 160)),
        window, visible, system, mandatory, 140);
    check(beyond.exceedsBudget(), "disjoint visible requests can exceed the cap");
    Result noBack = GestureExclusionRegion.clip(List.of(window), window, visible, new Insets(0, 0, 0, 0), mandatory, 150);
    check(noBack.rects().isEmpty() && !noBack.exceedsBudget(), "no gesture navigation");
    System.out.println("Gesture exclusion strips, mandatory insets and union budget passed");
  }
}
