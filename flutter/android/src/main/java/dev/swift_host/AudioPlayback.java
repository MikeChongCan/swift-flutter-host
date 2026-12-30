package dev.swift_host;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.MediaDataSource;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaPlayer;
import android.media.PlaybackParams;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.SystemClock;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.util.Log;
import android.util.LongSparseArray;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.FutureTask;
import org.json.JSONObject;

/** Local audio owned by one looper. JNI calls may come from other threads. */
final class AudioPlayback {
  private static final long VIBRATE = 4095;
  private static final int VIBRATION_MILLISECONDS = 400;
  private static Worker worker;

  private static synchronized Worker worker() {
    if (worker == null) worker = new Worker();
    return worker;
  }

  static byte[] call(String action, JSONObject options, byte[] data) throws Exception {
    Worker audio = worker();
    FutureTask<byte[]> command = new FutureTask<>(() -> audio.call(action, options, data));
    if (Looper.myLooper() == audio.handler.getLooper()) command.run();
    else if (!audio.handler.post(command)) throw new IOException("audio worker is unavailable");
    return command.get();
  }

  static synchronized void endSession() {
    if (worker == null) return;
    Worker audio = worker;
    audio.handler.post(audio::closeAll);
  }

  private static byte[] reply(Object value) { return value.toString().getBytes(StandardCharsets.UTF_8); }

  private static AudioAttributes attributes(boolean sound) {
    return new AudioAttributes.Builder()
        .setUsage(sound ? AudioAttributes.USAGE_ASSISTANCE_SONIFICATION : AudioAttributes.USAGE_MEDIA)
        .setContentType(sound ? AudioAttributes.CONTENT_TYPE_SONIFICATION : AudioAttributes.CONTENT_TYPE_MUSIC)
        .build();
  }

  private static final class Worker {
    final Handler handler;
    final LongSparseArray<Player> players = new LongSparseArray<>();
    long soundID = 65535;

    Worker() {
      HandlerThread thread = new HandlerThread("SwiftHost Audio");
      thread.start();
      handler = new Handler(thread.getLooper());
    }

    byte[] call(String action, JSONObject options, byte[] data) throws Exception {
      long id = options.optLong("id");
      String path = options.optString("path");
      switch (action) {
        case "audio.open": {
          Player player = new Player(this, id, path, data, false);
          players.put(id, player);
          return reply(player.duration + "," + channelCount(path, data));
        }
        case "sound.create": {
          if (soundID >= 0xFFFFFFFFL) return null;
          long newID = ++soundID;
          Player player = new Player(this, newID, path, data, true);
          if (player.duration > 30) {
            player.release();
            return null;
          }
          players.put(newID, player);
          return reply(newID);
        }
        case "sound.play": {
          long event = options.optLong("event");
          Context context = SystemServices.context;
          if (id == VIBRATE) {
            if (!vibrate(context)) return null;
            if (event != 0) handler.postDelayed(() -> MediaBridge.event(event, 1, null), VIBRATION_MILLISECONDS);
            return reply(true);
          }
          Player player = players.get(id);
          if (player == null || !player.sound) return null;
          AudioManager audio = context == null ? null : context.getSystemService(AudioManager.class);
          if (options.optBoolean("alert") && audio != null) {
            int mode = audio.getRingerMode();
            if (mode == AudioManager.RINGER_MODE_SILENT) {
              if (event != 0) MediaBridge.event(event, 1, null);
              return reply(true);
            }
            if (mode == AudioManager.RINGER_MODE_VIBRATE) {
              if (!vibrate(context)) return null;
              if (event != 0) handler.postDelayed(() -> MediaBridge.event(event, 1, null), VIBRATION_MILLISECONDS);
              return reply(true);
            }
          }
          player.sound(event);
          return reply(true);
        }
        case "audio.release":
        case "sound.dispose": {
          Player player = players.get(id);
          if (player == null || player.sound != action.equals("sound.dispose")) return null;
          players.remove(id);
          player.release();
          return reply(true);
        }
      }
      Player player = players.get(id);
      if (player == null || player.sound) return null;
      switch (action) {
        case "audio.prepare": player.prepare(); return reply(true);
        case "audio.play":
          if (options.optBoolean("clockProbe")) player.armProbe();
          player.play();
          return reply(true);
        case "audio.clockProbe": return player.takeProbe();
        case "audio.pause": player.pause(); return reply(true);
        case "audio.stop": player.stop(); return reply(true);
        case "audio.playing": return reply(player.playing);
        case "audio.position": return reply(player.position() / 1000.0);
        case "audio.seek":
          player.seek(Math.round(options.getDouble("value") * 1000));
          return reply(true);
        case "audio.volume":
          if (options.has("value")) player.volume((float) options.getDouble("value"), options.optLong("milliseconds"));
          return reply(player.volume);
        case "audio.pan":
          if (options.has("value")) {
            player.pan = (float) options.getDouble("value");
            player.applyVolume(player.gain);
          }
          return reply(player.pan);
        case "audio.rate":
          if (options.has("value")) {
            player.rate = (float) options.getDouble("value");
            player.applyRate();
          }
          return reply(player.rate);
        case "audio.rateEnabled":
          if (options.has("value")) {
            player.rateEnabled = options.getBoolean("value");
            player.applyRate();
          }
          return reply(player.rateEnabled);
        case "audio.loops":
          if (options.has("value")) player.setLoops(options.getLong("value"));
          return reply(player.loops);
        default: return null;
      }
    }

    void closeAll() {
      for (int index = 0; index < players.size(); index++) players.valueAt(index).release();
      players.clear();
    }
  }

  // Used by the Gate 0 fixture. A probe records the actual media clock even if
  // the app's UI cannot run. It never supplies a position to AVAudioPlayer.
  private static final class ClockProbe implements Runnable {
    final Player player;
    final long request = SystemClock.uptimeMillis();
    long started = -1, completed = -1, first = -1, last = -1, advanced = -1;
    int samples, now, maximum;
    boolean nativePlaying, everPlaying;
    String error = "none";

    ClockProbe(Player player) { this.player = player; }

    long elapsed() { return SystemClock.uptimeMillis() - request; }

    void sample() {
      if (!player.valid || !player.prepared) return;
      try {
        nativePlaying = player.media.isPlaying();
        now = player.media.getCurrentPosition();
        maximum = Math.max(maximum, now);
        everPlaying |= nativePlaying;
        last = elapsed();
        if (first < 0) first = last;
        if (advanced < 0 && nativePlaying && now > 0) advanced = last;
        samples++;
      } catch (RuntimeException e) {
        error = e.getClass().getSimpleName();
      }
    }

    @Override public void run() {
      sample();
      if (elapsed() < 2500 && player.valid) player.worker.handler.postDelayed(this, 25);
    }

    String result() {
      sample();
      return "start=" + started + "ms first=" + first + "ms last=" + last + "ms advancing=" + advanced
          + "ms completed=" + completed + "ms samples=" + samples + " current=" + now
          + "ms max=" + maximum + "ms nativePlaying=" + nativePlaying + " everPlaying=" + everPlaying
          + " bridgePlaying=" + player.playing + " bridgePosition=" + (player.seeking ? player.seekTarget : now)
          + "ms seeking=" + player.seeking + " error=" + error;
    }
  }

  private static final class Player {
    final Worker worker;
    final long id;
    final MediaPlayer media = new MediaPlayer();
    final boolean sound;
    final double duration;
    boolean prepared = true;
    boolean valid = true;
    boolean playing;
    boolean started;
    boolean seeking;
    boolean playAfterSeek;
    long seekTarget;
    long seekSent;
    long loops, remaining;
    long completion;
    float volume = 1, gain = 1, pan, rate = 1;
    boolean rateEnabled;
    boolean customRateApplied;
    Runnable fade;
    ClockProbe probe;

    Player(Worker worker, long id, String path, byte[] data, boolean sound) throws IOException {
      this.worker = worker;
      this.id = id;
      this.sound = sound;
      try {
        media.setAudioAttributes(attributes(sound));
        if (path.isEmpty()) media.setDataSource(new Bytes(data));
        else media.setDataSource(path);
        media.prepare();
        boolean audio = false;
        for (MediaPlayer.TrackInfo track : media.getTrackInfo()) {
          audio |= track.getTrackType() == MediaPlayer.TrackInfo.MEDIA_TRACK_TYPE_AUDIO;
        }
        if (!audio) throw new IOException("no audio track");
        duration = media.getDuration() / 1000.0;
        if (duration < 0) throw new IOException("unknown audio duration");
        media.setOnSeekCompleteListener(unused -> {
          try { didSeek(); }
          catch (RuntimeException error) { fail(); }
        });
        media.setOnCompletionListener(unused -> {
          try { completed(); }
          catch (RuntimeException error) { fail(); }
        });
        media.setOnErrorListener((unused, what, extra) -> {
          Log.w("SwiftHost", "Android audio failed with code " + what + " (extra " + extra + ")");
          fail();
          return true;
        });
      } catch (Exception error) {
        media.release();
        throw error;
      }
    }

    void prepare() throws IOException {
      if (!valid) throw new IOException("closed audio");
      if (prepared) return;
      media.prepare();
      prepared = true;
      applyVolume(gain);
      media.setLooping(loops < 0);
      if (seekTarget > 0) sendSeek();
    }

    void play() throws IOException {
      prepare();
      if (playing) return;
      if (!started) {
        remaining = loops;
        started = true;
      }
      if (seeking) playAfterSeek = true;
      else {
        if (probe != null) probe.started = probe.elapsed();
        media.start();
        playing = true;
        applyRate();
      }
    }

    void armProbe() {
      if (probe != null) worker.handler.removeCallbacks(probe);
      probe = new ClockProbe(this);
      worker.handler.post(probe);
    }

    byte[] takeProbe() {
      if (probe == null) return null;
      worker.handler.removeCallbacks(probe);
      final String report = probe.result();
      probe = null;
      return reply(report);
    }

    void pause() {
      playAfterSeek = false;
      if (!playing) return;
      media.pause();
      playing = false;
    }

    void stop() {
      if (prepared) {
        seekTarget = position();
        media.stop();
      }
      started = playing = prepared = seeking = playAfterSeek = false;
    }

    void sound(long event) throws IOException {
      finishSound();
      if (playing) pause();
      completion = event;
      seek(0);
      try {
        play();
      } catch (Exception error) {
        completion = 0;
        throw error;
      }
    }

    void setLoops(long count) {
      loops = remaining = count;
      if (prepared && valid) media.setLooping(loops < 0);
    }

    void applyRate() {
      float speed = rateEnabled ? rate : 1;
      // Setting PlaybackParams can start the native player. A fresh player already runs at normal speed.
      if (!playing || (speed == 1 && !customRateApplied)) return;
      media.setPlaybackParams(new PlaybackParams().allowDefaults().setSpeed(speed));
      customRateApplied = speed != 1;
    }

    void seek(long position) {
      seekTarget = Math.max(0, Math.min(position, Math.round(duration * 1000)));
      if (prepared && valid && !seeking) sendSeek();
    }

    void sendSeek() {
      seeking = true;
      seekSent = seekTarget;
      media.seekTo(seekSent, MediaPlayer.SEEK_CLOSEST);
    }

    void didSeek() {
      if (!seeking || !prepared || !valid) return;
      if (seekSent != seekTarget) {
        sendSeek();
        return;
      }
      seeking = false;
      if (playAfterSeek) {
        playAfterSeek = false;
        try {
          play();
        } catch (Exception error) {
          fail();
        }
      }
    }

    long position() { return seeking || !prepared || !valid ? seekTarget : media.getCurrentPosition(); }

    void completed() {
      if (!playing || !valid) return;
      if (probe != null) probe.completed = probe.elapsed();
      if (remaining > 0) {
        remaining--;
        media.start(); // PlaybackCompleted restarts from the beginning.
        applyRate();
        return;
      }
      started = playing = false;
      if (sound) finishSound();
      else MediaBridge.event(id, 1, null);
    }

    void fail() {
      if (!valid) return;
      prepared = started = playing = seeking = playAfterSeek = valid = false;
      if (sound) finishSound();
      else MediaBridge.event(id, 2, null);
    }

    void finishSound() {
      long event = completion;
      completion = 0;
      if (event != 0) MediaBridge.event(event, 1, null);
    }

    void volume(float value, long milliseconds) {
      if (fade != null) worker.handler.removeCallbacks(fade);
      volume = value;
      if (milliseconds <= 0) {
        fade = null;
        applyVolume(value);
        return;
      }
      long start = SystemClock.uptimeMillis();
      float from = gain;
      fade = new Runnable() {
        @Override public void run() {
          if (fade != this) return;
          float elapsed = Math.min(1, (SystemClock.uptimeMillis() - start) / (float) milliseconds);
          try { applyVolume(from + (value - from) * elapsed); }
          catch (RuntimeException error) { fail(); return; }
          if (elapsed < 1) worker.handler.postDelayed(this, 16);
          else fade = null;
        }
      };
      worker.handler.post(fade);
    }

    void applyVolume(float value) {
      gain = value;
      if (valid && prepared) {
        media.setVolume(gain * (1 - Math.max(0, pan)), gain * (1 + Math.min(0, pan)));
      }
    }

    void release() {
      valid = false;
      if (fade != null) worker.handler.removeCallbacks(fade);
      if (probe != null) worker.handler.removeCallbacks(probe);
      media.release();
      finishSound();
    }
  }

  private static boolean vibrate(Context context) {
    Vibrator motor = context == null ? null : context.getSystemService(Vibrator.class);
    if (motor == null || !motor.hasVibrator()) return false;
    motor.vibrate(VibrationEffect.createOneShot(VIBRATION_MILLISECONDS, VibrationEffect.DEFAULT_AMPLITUDE), attributes(true));
    return true;
  }

  private static int channelCount(String path, byte[] data) {
    MediaExtractor tracks = new MediaExtractor();
    try {
      if (path.isEmpty()) tracks.setDataSource(new Bytes(data));
      else tracks.setDataSource(path);
      for (int index = 0; index < tracks.getTrackCount(); index++) {
        MediaFormat format = tracks.getTrackFormat(index);
        String mime = format.getString(MediaFormat.KEY_MIME);
        if (mime != null && mime.startsWith("audio/") && format.containsKey(MediaFormat.KEY_CHANNEL_COUNT))
          return format.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
      }
    } catch (Exception error) {
      // Other codecs can be played even if MediaExtractor cannot read their metadata.
    } finally {
      tracks.release();
    }
    Log.w("SwiftHost", "Android did not report the audio channel count");
    return 0;
  }

  private static final class Bytes extends MediaDataSource {
    private final byte[] data;
    Bytes(byte[] data) { this.data = data; }
    @Override public long getSize() { return data.length; }
    @Override public int readAt(long position, byte[] target, int offset, int size) {
      if (size == 0) return 0;
      if (position < 0 || position >= data.length) return -1;
      int count = Math.min(size, data.length - (int) position);
      System.arraycopy(data, (int) position, target, offset, count);
      return count;
    }
    @Override public void close() {}
  }
}
