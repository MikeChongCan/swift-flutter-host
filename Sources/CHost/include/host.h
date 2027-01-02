// The C interface between Dart and Swift, version 5. Dart calls the sf_ functions that Swift exports (listed at the end);
// the rest is the native part that Swift itself uses.
#ifndef SF_HOST_H
#define SF_HOST_H
#include <stdbool.h>
#include <stdint.h>

#define SF_ABI_VERSION 5

/// A C function that Dart looks up by name. A Windows DLL shows only what is marked.
#ifdef _WIN32
#define SF_FOR_DART __declspec(dllexport)
#else
#define SF_FOR_DART __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/// Width, height, baseline and four ink edges in points. Pass NULL to check the name.
/// Returns -1 if unmeasured, 1 for a mirrored glyph, otherwise 0.
int32_t sf_symbol_metrics(const char *name, int32_t variant, bool rtl, double size, double *result);

// MARK: Threads and time

int64_t sf_thread_id(void);
/// The thread the process started with.
bool sf_is_process_main_thread(void);
/// Seconds on the clock of Flutter's frame timestamps (monotonic since boot).
SF_FOR_DART double sf_monotonic_time(void);

/// Android: the system log, tag GATE. Elsewhere: standard error.
SF_FOR_DART void sf_log(const char *line);

#ifdef __ANDROID__
/// Startup marks on the same uptime clock as the Android plugin.
void sf_startup_mark(const char *event) __attribute__((visibility("hidden")));
#endif

// MARK: Pump (plan, rule 5)
//
// One thread per process waits on the main queue's handle and asks Dart to drain. Its state changes only under a lock:
//   NO_PORT      no session, or the last post failed: the thread is parked
//   WAITING      it waits on the handle
//   OUTSTANDING  Dart was asked and has not drained yet: the thread is parked
// So at most one wake is outstanding, and a drain that answers no wake releases nothing.

/// Dart_PostCObject
typedef bool (*sf_post_fn)(int64_t port, void *message);

typedef enum { SF_PUMP_NO_PORT = 0, SF_PUMP_WAITING = 1, SF_PUMP_OUTSTANDING = 2 } sf_pump_state;

typedef struct {
    int32_t state;
    int32_t outstanding;
    /// `extra`: wakes that reached Dart while none was outstanding. Always 0.
    int64_t posted, answered, failed, extra;
} sf_pump_stats;

/// Starts slow work on a thread of its own; the first sf_attach waits until it has ended. Windows only: a quarter of a second (pump.c).
/// Dart calls it when it opens the library. A Windows app that must show its first frame early also calls it at the start of the process.
/// Code of the app that uses global queues must not run before sf_attach.
SF_FOR_DART void sf_prepare(void);
/// `handle`: a file descriptor that is readable while there is work, or on Windows an auto-reset event. Starts the thread once.
/// Returns whether it runs.
bool sf_pump_start(intptr_t handle);
/// `engine`: whose isolate the port belongs to, 0 if unknown.
void sf_pump_attach(sf_post_fn post, int64_t port, int64_t engine);
void sf_pump_detach(void);
/// The engine has gone and took its isolate along, without a call from Dart. Nothing is posted to it any more. Used on Android,
/// where Swift code runs only inside a call from Dart: the graph stays as it is until the next engine attaches, as after a hot restart. The app
/// has saved when it went to the background. Nothing happens if another engine is attached.
void sf_engine_ended(int64_t engine);
/// Resets the handle. Call before the queue runs, so that work queued meanwhile signals again. Returns whether a wake is outstanding.
bool sf_pump_begin_drain(void);
/// `answers`: what sf_pump_begin_drain returned.
void sf_pump_end_drain(bool answers);
void sf_pump_count_extra_wake(void);
SF_FOR_DART void sf_pump_read_stats(sf_pump_stats *stats);

// MARK: Run loop timer on Windows (plan, rule 6)

/// Calls `fire` from the message loop after `delay` seconds (10 ms at least), unless it is already armed for an earlier time.
void sf_native_timer_arm(double delay, void (*fire)(void));
void sf_native_timer_cancel(void);

// MARK: Callbacks into Dart

/// Text layout for Swift, called only inside a call from Dart. `text` is one text in the wire format; `width` -1: unbounded.
/// Fills width, height, first baseline and line height. For text with inline symbols (wire v2)
/// the fifth float is the last baseline. `width` -2 selects the measured paragraph packet
/// with its own proposal and result capacity. Returns 0, or another number if Dart failed.
typedef int32_t (*sf_measure_fn)(const uint8_t *text, int32_t length, float width, float *result);

/// The portion of each exclusion that intersects the SwiftView, in logical points.
typedef struct {
    double top, left, bottom, right;
} sf_insets;

typedef struct {
    double width, height, pixel_ratio, font_scale;
    sf_insets container, keyboard;
    int32_t is_dark, is_rtl;
} sf_view_metrics;

typedef struct {
    int32_t abi_version;
    int32_t scene;
    sf_post_fn post;
    int64_t port;
    sf_measure_fn measure;
    sf_view_metrics metrics;
    double time;
    /// 0 active, 1 inactive, 2 background, 3 background task without a window
    int32_t phase;
    /// Flutter's number of the engine (PlatformDispatcher.engineId), 0 if it has none.
    int64_t engine;
    /// The pictures of the app's asset catalog in the wire format, read during sf_attach only: a count (uint32), then for each its name, width
    /// and height in points (float) and whether it is a template (one byte). Swift lays out with these sizes. NULL and 0: none.
    const uint8_t *images;
    int32_t images_length;
} sf_attach_info;

// MARK: Text input channel on Android (plan, rule 21)

/// Hands a message of `flutter/textinput` to Android's text plugin in this call; Flutter itself would post it to the main looper, and a
/// key that Android handles before that is made on the old text. Returns the length of the reply (`reply` is valid until the next call),
/// 0 for an empty reply, -1 if there is no direct way: then send it as Flutter does. Not in the middle of other messages: keep their order.
/// `is_in_edit`: Android's text plugin is telling Dart about an edit right now, so the message waits until that edit has ended. It is handled
/// before the next key and before the next message. The reply is a success.
/// `engine`: the caller's own, so that a closing engine cannot reach the text plugin of the next one.
SF_FOR_DART int32_t sf_text_channel_send(int64_t engine, const uint8_t *message, int32_t length, bool is_in_edit, const uint8_t **reply);
/// Handles the messages that wait. Call before a key of a real keyboard is handled.
SF_FOR_DART void sf_text_channel_flush(void);
/// Main thread. Bind activity services to this graph's engine, or -1 to unbind.
bool sf_select_engine(int64_t engine);
#ifdef __ANDROID__
/// The saved state of the selected Flutter activity. Called only during a Dart call.
int32_t sf_restore_scene(int32_t scene, uint8_t *bytes, int32_t capacity, bool *restored);
bool sf_scene_ready(void);
bool sf_save_scene(const uint8_t *bytes, int32_t length);
#endif

// MARK: Services of the system
//
// Only what must answer at once. Haptics and announcements go through Dart (operation `service` of a batch).

enum {
    /// This platform has no such service here.
    SF_SERVICE_MISSING = -1,
    /// The system refused, or there is no text.
    SF_SERVICE_FAILED = 0,
    SF_SERVICE_DONE = 1,
};

#ifdef __ANDROID__
/// Queue a window change on the active Android activity, on the main thread.
bool sf_screen_changed(void);
/// Android backup exclusion. Pass -1 to read or 0/1 to update. Negative results are errors.
int32_t sf_backup_mark(const uint8_t *path, int32_t length, int32_t operation);
#endif

/// Opens a link in the app that the user has for it. UTF-8. On Windows not on the thread of the window: it can take long, and it handles
/// window messages meanwhile. On Android on the main thread only; "app-settings:" is the app's page in the system's settings.
int32_t sf_open_link(const uint8_t *url, int32_t length);
/// Opens a file, only for reading, in the app that the user has for it. A path in UTF-8. Threads as for sf_open_link. On Windows not a program or a
/// script: no kind that Windows counts as dangerous, and none whose command takes arguments for the file.
int32_t sf_open_file(const uint8_t *path, int32_t length);
/// Main thread only, both. UTF-8. Writing NULL empties the clipboard. `text` is valid until the next read.
int32_t sf_write_clipboard(const uint8_t *text, int32_t length);
int32_t sf_read_clipboard(const uint8_t **text, int32_t *length);
/// Flutter plays nothing for success, warning and error before Android 11.
bool sf_has_notification_haptics(void);

typedef void (*sf_picked_fn)(int32_t id, const uint8_t *url, int32_t url_length, const uint8_t *type, int32_t type_length, const uint8_t *name, int32_t name_length);
typedef void (*sf_activity_fn)(int32_t, const uint8_t *, int32_t);
bool sf_activity(int32_t id, const uint8_t *data, int32_t size, sf_activity_fn done);
bool sf_activity_register(void *java);
/// Presents on the main thread and returns at once. On DONE, `done` is called once on any thread.
#ifdef __ANDROID__
/// UTF-8 JSON entries (url, type, name), or NULL on cancellation. A zero limit uses the system maximum.
typedef void (*sf_picked_batch_fn)(int32_t id, const uint8_t *data, int32_t length);
int32_t sf_pick_media_batch(int32_t id, bool images, bool videos, int32_t limit, bool ordered, sf_picked_batch_fn done);
#else
/// The UTF-8 path is valid during the call. NULL means cancellation.
int32_t sf_pick_media(int32_t id, bool images, bool videos, sf_picked_fn done);
#endif
/// Android: writes what a content: address stands for to a file. Not on the main thread, it can take long.
int32_t sf_copy_media(const uint8_t *url, int32_t url_length, const uint8_t *path, int32_t path_length);

// MARK: Notifications
//
// Android's Java side keeps them, so that they are shown without Swift and Dart (Notifications.java). Any thread may call.

enum {
    /// Answers "0": the user has not been asked, "1": not allowed, "2": allowed.
    SF_NOTIFY_STATUS,
    /// A notification as JSON (NotificationRecord in the engine).
    SF_NOTIFY_ADD,
    /// Shows it now, also while the app is in front.
    SF_NOTIFY_SHOW,
    /// Answers a JSON list of notifications.
    SF_NOTIFY_PENDING,
    /// A JSON list of identifiers; no text: all.
    SF_NOTIFY_REMOVE,
    SF_NOTIFY_CLEAR,
    /// A JSON object: identifier -> list of buttons.
    SF_NOTIFY_CATEGORIES,
    /// From now on what is due while the app is in front waits for SF_NOTIFY_ARRIVALS.
    SF_NOTIFY_LISTEN,
    /// JSON lists, each notification once: due while the app is in front, and opened by the user.
    SF_NOTIFY_ARRIVALS,
    SF_NOTIFY_ANSWERS,
    /// Main thread only. The answer comes as an event.
    SF_NOTIFY_ASK,
};
enum { SF_NOTIFY_EVENT_WAITING = 0, SF_NOTIFY_EVENT_ALLOWED = 1, SF_NOTIFY_EVENT_NOT_ALLOWED = 2 };

/// Called during sf_notify if the operation has an answer.
typedef void (*sf_text_fn)(void *context, const uint8_t *text, int32_t length);
/// `text` NULL: none. MISSING: this system has none.
int32_t sf_notify(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context);
/// `event` comes on any thread. Call it once, before the first operation.
void sf_notify_events(void (*event)(int32_t event));
/// Android's WorkManager. Requests and replies are copied during this call.
int32_t sf_background_task(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context);

// MARK: System clock

enum {
    SF_TIME_ZONE_CHANGED = 1,
    SF_CLOCK_CHANGED = 2,
    SF_CALENDAR_DAY_CHANGED = 4
};
#ifdef _WIN32
/// Before Swift first asks for a zone. The Windows runner and Dart call sf_prepare.
void sf_prepare_time_zone(void);
/// Check again on the main thread after a Windows broadcast or a resume.
bool sf_refresh_time_zone(void);
#endif
/// Android delivers pending changes together, with TZFILE set. On Windows a broadcast
/// means the zone may have changed. Check in the next call from Dart.
void sf_time_zone_changes(void (*changed)(int32_t));

#ifdef __ANDROID__
/// `java`: the JNIEnv of a call from the plugin's Java code. False: Java has an exception, the plugin and this library do not fit.
bool sf_services_register(void *java);
bool sf_media_register(void *java);
bool sf_notifications_register(void *java);
bool sf_time_zone_register(void *java);
bool sf_formatter_zone_known(const char *name);
#endif

// MARK: What every call returns (plan, rule 4)

enum {
    SF_WANTS_FRAME = 1,
    /// `text` (and the selection, unless it is negative) replaces the value of the field `text_node`.
    SF_HAS_TEXT = 2,
    /// Current state on every answer, even without a batch.
    SF_CAN_GO_BACK = 4,
    /// This call to sf_back consumed the press.
    SF_HANDLED_BACK = 8,
    /// The hardware key was consumed by onKeyPress or a shortcut.
    SF_HANDLED_KEY = 16,
    /// Report submission of this batch's new entrances.
    SF_REPORT_SUBMISSION = 32,
    /// The target accepted the current drag event.
    SF_HANDLED_DRAG = 64,
};

enum { SF_TEXT_FROM_APP = 1, SF_TEXT_TRANSFORMED = 2 };

/// Valid until the next call.
typedef struct {
    uint32_t flags;
    int32_t text_node, text_origin;
    int32_t selection_start, selection_end;
    int32_t text_length, batch_length;
    int32_t session;
    const uint8_t *text;
    const uint8_t *batch;
    /// Seconds until sf_timers must be called; negative: not needed.
    double deadline;
} sf_record;

/// Counters for the gates. All zero in a correct run, except the edits.
typedef struct {
    int64_t edits;
    int64_t order_errors;
    int64_t refused_edits;
    int64_t suppressed_transforms;
    int64_t measures;
    int64_t measures_outside_call;
    int64_t failed_measures;
    int64_t unsupported;
} sf_session_stats;

// MARK: Exported by Swift
//
//   int32_t          sf_check_threads(void)                       bits: 1 process main thread, 2 Thread.isMainThread. 3 = go on
//   bool             sf_background_available(int64_t engine)      before app setup, on a cold Android worker
//   const sf_record *sf_attach(const sf_attach_info *)            NULL: refused
//                                                                 the record has the number of the new session
//   void             sf_detach(int32_t session)                   nothing happens if another session is attached
//
// The others name the session that they mean. If another one is attached, nothing happens and the record has that one's number: an engine
// that is still closing must not act on the session of the next one.
//   const sf_record *sf_frame(int32_t session, double time, const sf_view_metrics *metrics)
//   const sf_record *sf_back(int32_t session)
//   const sf_record *sf_drain(int32_t session)
//   const sf_record *sf_timers(int32_t session)
//   const sf_record *sf_event(int32_t session, int32_t node, int32_t type, double a, double b, double c, const uint8_t *text, int32_t length)
//     -70: hardware key. Focused node or 0, key scalar, modifiers, phase and UTF-8 characters.
//     -71: incoming URL as UTF-8. a = 1 for the Android launch route, 0 for a new delivery.
//     -72: primary Flutter locale as a UTF-8 language tag.
//     -73: frame submitted, a = monotonic time, b = display interval (seconds).
//     -76: update from the owning native activity as UTF-8 JSON.
//   const sf_record *sf_edit(int32_t session, int32_t node, int64_t sequence, const uint8_t *text, int32_t length, int32_t start, int32_t end, int32_t composing)
//                                                                 start < 0: no selection
//   const sf_record *sf_phase(int32_t session, int32_t phase)                      0 active, 1 inactive, 2 background
//   void             sf_read_session_stats(sf_session_stats *)

#ifdef __cplusplus
}
#endif
#endif
