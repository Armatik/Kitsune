// SPDX-License-Identifier: GPL-3.0-or-later
package net.armatik.kitsune;

import android.app.Activity;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Color;
import android.net.Uri;
import android.view.Gravity;
import android.view.SurfaceView;
import android.view.ViewGroup;
import android.view.WindowInsetsController;
import android.widget.FrameLayout;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.Player;
import androidx.media3.common.VideoSize;
import androidx.media3.exoplayer.ExoPlayer;
import org.gtk.android.GlibContext;

/** Android composes the decoder surface below GTK's RGBA SurfaceView. */
final class VideoLayer extends FrameLayout implements Player.Listener {
    private static final int BUFFERING = 0, PLAYING = 1, PAUSED = 2, ENDED = 3, ERROR = 4;
    private static native void report(int session, int state, double seconds,
                                      double duration, double buffered);

    private int session;
    private final SurfaceView output;
    private final ExoPlayer player;
    private final Runnable tick = this::publish;
    private float aspect = 16f / 9;
    private boolean resume;
    private boolean released;
    private static final int LIGHT_BARS = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
        | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
    private final WindowInsetsController bars;
    private final int oldAppearance;
    private final Activity activity;
    private final int oldOrientation;
    private boolean rotated;

    static VideoLayer find(Activity activity) {
        return activity.findViewById(android.R.id.content).findViewWithTag(VideoLayer.class);
    }

    static void dispatch(Activity activity, int id, String action, double value, String uri) {
        if (activity.isDestroyed()) return;
        VideoLayer video = find(activity);
        if ("open".equals(action) || "open-paused".equals(action)) {
            if (video == null) video = new VideoLayer(activity);
            video.session = id;
            video.open(uri, value, "open-paused".equals(action));
        } else if (video != null && id == video.session) {
            video.command(action, value);
        }
    }

    private VideoLayer(Activity activity) {
        super(activity);
        this.activity = activity;
        oldOrientation = activity.getRequestedOrientation();
        bars = activity.getWindow().getInsetsController();
        oldAppearance = bars.getSystemBarsAppearance();
        bars.setSystemBarsAppearance(0, LIGHT_BARS);
        setTag(VideoLayer.class);
        setBackgroundColor(Color.BLACK);
        output = new SurfaceView(activity);
        addView(output, new LayoutParams(-1, -1, Gravity.CENTER));
        ViewGroup content = activity.findViewById(android.R.id.content);
        content.addView(this, new ViewGroup.LayoutParams(-1, -1));
        player = new ExoPlayer.Builder(activity)
            .setAudioAttributes(AudioAttributes.DEFAULT, true)
            .setHandleAudioBecomingNoisy(true)
            .build();
        player.setVideoSurfaceView(output);
        player.addListener(this);
    }

    private void open(String url, double seconds, boolean paused) {
        if (url == null || !"https".equalsIgnoreCase(Uri.parse(url).getScheme())) {
            player.stop();
            notifyGtk(ERROR);
            return;
        }
        player.setMediaItem(new MediaItem.Builder().setUri(url)
            .setMimeType(MimeTypes.APPLICATION_M3U8).build(), Math.round(seconds * 1000));
        player.setPlayWhenReady(!paused);
        player.prepare();
    }

    private void command(String action, double value) {
        switch (action) {
            case "rotate":
                boolean landscape = getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
                activity.setRequestedOrientation(landscape ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                                                           : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
                rotated = true;
                break;
            case "stop": player.stop(); break;
            case "play": player.play(); break;
            case "pause": player.pause(); break;
            case "toggle": player.setPlayWhenReady(!player.getPlayWhenReady()); break;
            case "volume": player.setVolume((float) value); break;
            case "rate": player.setPlaybackSpeed((float) value); break;
            case "seek": player.seekTo(Math.round(value * 1000)); break;
            case "release": release(); break;
        }
    }

    void foreground(boolean visible) {
        if (!visible) {
            resume = player.getPlayWhenReady();
            player.pause();
        } else if (resume) {
            resume = false;
            player.play();
        }
    }

    @Override public void onVideoSizeChanged(VideoSize size) {
        if (size.width > 0 && size.height > 0) {
            aspect = size.width * size.pixelWidthHeightRatio / size.height;
            requestLayout();
        }
    }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        super.onMeasure(widthSpec, heightSpec);
        int width = getMeasuredWidth(), height = getMeasuredHeight();
        output.measure(MeasureSpec.makeMeasureSpec(Math.min(width, Math.round(height * aspect)), MeasureSpec.EXACTLY),
                       MeasureSpec.makeMeasureSpec(Math.min(height, Math.round(width / aspect)), MeasureSpec.EXACTLY));
    }

    @Override public void onEvents(Player source, Player.Events events) { publish(); }

    private void publish() {
        if (released) return;
        removeCallbacks(tick);
        setKeepScreenOn(player.getPlayWhenReady() && player.getPlayerError() == null
            && player.getPlaybackState() != Player.STATE_IDLE && player.getPlaybackState() != Player.STATE_ENDED);
        if (player.getPlayerError() != null) {
            notifyGtk(ERROR);
        } else if (player.getPlaybackState() == Player.STATE_ENDED) {
            notifyGtk(ENDED);
        } else if (player.getPlaybackState() == Player.STATE_BUFFERING) {
            notifyGtk(BUFFERING);
        } else if (player.getPlaybackState() == Player.STATE_READY) {
            notifyGtk(player.isPlaying() ? PLAYING : PAUSED);
            if (player.isPlaying()) postDelayed(tick, 500);
        }
    }

    private void notifyGtk(int state) {
        double seconds = player.getCurrentPosition() / 1000.0;
        double duration = Math.max(0, player.getDuration()) / 1000.0;
        double buffered = player.getBufferedPosition() / 1000.0;
        int id = session;
        GlibContext.runOnMain(() -> report(id, state, seconds, duration, buffered));
    }

    void release() {
        released = true;
        if (!activity.isDestroyed()) {
            bars.setSystemBarsAppearance(oldAppearance, LIGHT_BARS);
            if (rotated) activity.setRequestedOrientation(oldOrientation);
        }
        removeCallbacks(tick);
        player.removeListener(this);
        player.release();
        ((ViewGroup) getParent()).removeView(this);
    }
}
