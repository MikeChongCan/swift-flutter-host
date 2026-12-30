package dev.swift_host;

/** One main-thread request survives activity recreation with the engine that owns it. */
final class WebTabRequest {
  private int id;
  private boolean opened;

  WebTabRequest(int id) { this.id = id; }

  boolean owns(int candidate) { return id != 0 && id == candidate; }

  /** First resume opens the browser. Resuming again means Back from the browser. */
  boolean openOnce() {
    if (id == 0 || opened) return false;
    opened = true;
    return true;
  }

  /** Consume before starting the owner. CLEAR_TOP can remove the entry under the browser. */
  int take() {
    int result = id;
    id = 0;
    return result;
  }

  /** A singleTask owner may be brought to the front without resuming this activity. */
  int removed(boolean finishing, boolean changingConfiguration) {
    return finishing && !changingConfiguration ? take() : 0;
  }
}
