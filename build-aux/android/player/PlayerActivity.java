// SPDX-License-Identifier: GPL-3.0-or-later
package net.armatik.kitsune;

import android.app.Activity;
import android.graphics.Color;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.SurfaceHolder;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.widget.FrameLayout;
import android.widget.MediaController;
import android.widget.ProgressBar;
import android.widget.VideoView;

public final class PlayerActivity extends Activity implements SurfaceHolder.Callback {
    private static final int FAILED = -2;
    private PlaybackView video;
    private ProgressBar loading;
    private MediaController controls;
    private boolean seeking;
    private boolean foreground;

    private final class PlaybackView extends VideoView {
        PlaybackView() { super(PlayerActivity.this); }

        @Override public void seekTo(int milliseconds) {
            position = Math.max(0, milliseconds);
            seeking = true;
            super.seekTo(position);
        }

        @Override public void start() {
            resume = true;
            super.start();
        }

        @Override public void pause() {
            resume = false;
            super.pause();
        }

        void suspendPlayback() { super.pause(); }
    }

    private boolean resume = true;
    private boolean prepared;
    private int position;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        String url = getIntent().getStringExtra("url");
        if (url == null || !"https".equalsIgnoreCase(Uri.parse(url).getScheme())) {
            setResult(FAILED);
            finish();
            return;
        }
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        video = new PlaybackView();
        video.getHolder().addCallback(this);
        root.addView(video, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        loading = new ProgressBar(this);
        root.addView(loading, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        setContentView(root);
        getWindow().setDecorFitsSystemWindows(false);
        WindowInsetsController bars = getWindow().getInsetsController();
        bars.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
        bars.hide(WindowInsets.Type.systemBars());

        position = state == null ? getIntent().getIntExtra("seconds", 0) * 1000
                                 : state.getInt("position");
        resume = state == null || state.getBoolean("resume");
        controls = new MediaController(this);
        video.setMediaController(controls);
        root.setOnClickListener(v -> {
            if (controls.isShowing()) controls.hide();
            else if (prepared) controls.show();
        });
        video.setOnPreparedListener(player -> {
            prepared = true;
            player.setOnSeekCompleteListener(mp -> {
                seeking = false;
                if (!resume) loading.setVisibility(View.GONE);
                else if (foreground && !video.isPlaying()) video.start();
            });
            if (position > 0) video.seekTo(position);
            else if (resume && foreground) video.start();
            else loading.setVisibility(View.GONE);
        });
        video.setOnInfoListener((player, what, extra) -> {
            if (what == MediaPlayer.MEDIA_INFO_BUFFERING_START) {
                loading.setVisibility(View.VISIBLE);
            } else if (what == MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START ||
                       what == MediaPlayer.MEDIA_INFO_BUFFERING_END) {
                loading.setVisibility(View.GONE);
            }
            return false;
        });
        video.setOnErrorListener((player, what, extra) -> {
            setResult(FAILED);
            finish();
            return true;
        });
        video.setOnCompletionListener(player -> {
            setResult(RESULT_OK);
            finish();
        });
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::closePlayer);
        }
        video.setVideoURI(Uri.parse(url));
    }

    @Override protected void onResume() {
        super.onResume();
        foreground = true;
        if (prepared && !seeking && resume) video.start();
    }

    @Override protected void onPause() {
        foreground = false;
        if (video != null) {
            rememberPosition();
            controls.hide();
            video.suspendPlayback();
        }
        super.onPause();
    }

    private void rememberPosition() {
        // MediaPlayer may still report the old frame after a seek.
        if (prepared && !seeking) {
            int current = video.getCurrentPosition();
            if (current > 0) position = current;
        }
    }

    @Override public void surfaceCreated(SurfaceHolder holder) {}
    @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {}

    @Override public void surfaceDestroyed(SurfaceHolder holder) {
        prepared = false;
        seeking = false;
        loading.setVisibility(View.VISIBLE);
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        rememberPosition();
        super.onSaveInstanceState(state);
        state.putInt("position", position);
        state.putBoolean("resume", resume);
    }

    @Override public void onBackPressed() {
        closePlayer();
    }

    private void closePlayer() {
        // Positive result codes carry elapsed seconds. Zero leaves progress intact.
        rememberPosition();
        if (prepared) setResult(position / 1000);
        finish();
    }
}
