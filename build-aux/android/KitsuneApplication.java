// SPDX-License-Identifier: GPL-3.0-or-later
package net.armatik.kitsune;

import android.util.Log;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import org.gtk.android.RuntimeApplication;

public final class KitsuneApplication extends RuntimeApplication {
    @Override public void onCreate() {
        // Java and translated ARM libraries can see different process environments.
        String language = getResources().getConfiguration().getLocales().get(0).getLanguage();
        try {
            Files.write(new File(getCacheDir(), "language").toPath(), language.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        } catch (IOException e) {
            Log.w("Kitsune", "Cannot pass locale to GTK", e);
        }
        super.onCreate();
        registerActivityLifecycleCallbacks(new EdgeToEdge());
    }
}
