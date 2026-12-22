// SPDX-License-Identifier: GPL-3.0-or-later
package net.armatik.kitsune;

import android.app.Activity;
import android.app.Application.ActivityLifecycleCallbacks;
import android.graphics.Color;
import android.graphics.Insets;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;

import org.gtk.android.GlibContext;
import org.gtk.android.ToplevelActivity;

/** Let GTK paint behind the bars while GDK still handles IME and side cutouts. */
final class EdgeToEdge implements ActivityLifecycleCallbacks {
    private static native void updatePadding(int top, int bottom);

    @Override public void onActivityPostCreated(Activity activity, Bundle state) {
        if (!(activity instanceof ToplevelActivity)) return;
        System.loadLibrary("kitsune");
        Window window = activity.getWindow();
        window.setDecorFitsSystemWindows(false);
        if (Build.VERSION.SDK_INT < 35) {
            window.setStatusBarColor(Color.TRANSPARENT);
            window.setNavigationBarColor(Color.TRANSPARENT);
        }
        // Preserve the system's contrast protection for three-button navigation.
        View content = activity.findViewById(android.R.id.content);
        int[] last = { -1, -1 };
        content.setOnApplyWindowInsetsListener((view, insets) -> {
            Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            int bottom = insets.isVisible(WindowInsets.Type.ime()) ? 0 : safe.bottom;
            float density = Build.VERSION.SDK_INT >= 34
                ? activity.getWindowManager().getCurrentWindowMetrics().getDensity()
                : view.getResources().getDisplayMetrics().density;
            int topDp = (int) Math.ceil(safe.top / density);
            int bottomDp = (int) Math.ceil(bottom / density);
            if (topDp != last[0] || bottomDp != last[1]) {
                last[0] = topDp;
                last[1] = bottomDp;
                GlibContext.runOnMain(() -> updatePadding(topDp, bottomDp));
            }
            return insets.inset(0, safe.top, 0, bottom);
        });
        content.requestApplyInsets();
    }

    @Override public void onActivityCreated(Activity a, Bundle state) {}
    @Override public void onActivityStarted(Activity a) {}
    @Override public void onActivityResumed(Activity a) {
        if (!(a instanceof ToplevelActivity)) return;
        VideoLayer video = VideoLayer.find(a);
        if (video != null) video.foreground(true);
    }
    @Override public void onActivityPaused(Activity a) {
        if (!(a instanceof ToplevelActivity)) return;
        VideoLayer video = VideoLayer.find(a);
        if (video != null) video.foreground(false);
    }
    @Override public void onActivityStopped(Activity a) {}
    @Override public void onActivitySaveInstanceState(Activity a, Bundle state) {}
    @Override public void onActivityDestroyed(Activity a) {
        if (!(a instanceof ToplevelActivity)) return;
        VideoLayer video = VideoLayer.find(a);
        if (video != null) video.release();
    }
}
