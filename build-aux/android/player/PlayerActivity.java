// SPDX-License-Identifier: GPL-3.0-or-later
package net.armatik.kitsune;

import android.app.Activity;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.widget.FrameLayout;
import android.widget.MediaController;
import android.widget.ProgressBar;
import android.widget.VideoView;

public final class PlayerActivity extends Activity {
    private static final int FAILED = -2;
    private VideoView video;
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
        video = new VideoView(this);
        root.addView(video, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        ProgressBar loading = new ProgressBar(this);
        root.addView(loading, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        setContentView(root);
        getWindow().setDecorFitsSystemWindows(false);
        WindowInsetsController bars = getWindow().getInsetsController();
        bars.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
        bars.hide(WindowInsets.Type.systemBars());

        position = state == null ? getIntent().getIntExtra("seconds", 0) * 1000
                                 : state.getInt("position");
        resume = state == null || state.getBoolean("resume");
        video.setMediaController(new MediaController(this));
        video.setOnPreparedListener(player -> {
            loading.setVisibility(View.GONE);
            prepared = true;
            if (position > 0) video.seekTo(position);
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
        if (video != null && resume) video.start();
    }

    @Override protected void onPause() {
        if (video != null) {
            if (prepared) {
                position = video.getCurrentPosition();
                resume = video.isPlaying();
            }
            video.pause();
        }
        super.onPause();
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putInt("position", position);
        state.putBoolean("resume", resume);
    }

    @Override public void onBackPressed() {
        closePlayer();
    }

    private void closePlayer() {
        // Positive result codes carry elapsed seconds. Zero leaves progress intact.
        if (prepared) setResult(Math.max(0, video.getCurrentPosition() / 1000));
        finish();
    }
}
