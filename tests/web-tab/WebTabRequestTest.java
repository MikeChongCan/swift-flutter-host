package dev.swift_host;

/** Exercise the same process-local request state used by the Android activity. */
public final class WebTabRequestTest {
  private static void check(boolean value) {
    if (!value) throw new AssertionError();
  }

  public static void main(String[] args) {
    WebTabRequest launcher = new WebTabRequest(11);
    check(launcher.owns(11) && !launcher.owns(12));
    check(launcher.openOnce());
    // Reopening a singleTask owner removes the intermediary without a second onResume.
    check(launcher.removed(true, false) == 11);
    check(!launcher.owns(11) && launcher.take() == 0);

    WebTabRequest redirect = new WebTabRequest(12);
    check(redirect.openOnce());
    // A matching redirect claims the result before returning to the old task.
    check(redirect.take() == 12);
    check(redirect.removed(true, false) == 0 && redirect.take() == 0);

    WebTabRequest back = new WebTabRequest(13);
    check(back.openOnce());
    check(back.removed(false, true) == 0 && back.removed(false, false) == 0);
    check(back.owns(13) && !back.openOnce());
    check(back.take() == 13 && back.removed(true, false) == 0);

    WebTabRequest stale = new WebTabRequest(0);
    check(!stale.owns(0) && !stale.openOnce() && stale.removed(true, false) == 0);
    System.out.println("Web tab launcher return, redirect, recreation and Back passed");
  }
}
