// SPDX-License-Identifier: GPL-3.0-or-later
#include <gtk/gtk.h>
#include <jni.h>

/* Called on the GTK thread. Each display owns its own inset provider. */
JNIEXPORT void JNICALL
Java_net_armatik_kitsune_EdgeToEdge_updatePadding (JNIEnv *env, jclass type,
                                                  jint top, jint bottom)
{
    GdkDisplay *display = gdk_display_get_default ();
    if (!display) return;
    GtkCssProvider *provider = g_object_get_data (G_OBJECT (display), "kitsune-insets");
    if (!provider) {
        provider = gtk_css_provider_new ();
        g_object_set_data_full (G_OBJECT (display), "kitsune-insets", provider, g_object_unref);
        gtk_style_context_add_provider_for_display (display, GTK_STYLE_PROVIDER (provider),
                                                    GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    }
    g_autofree char *css = g_strdup_printf (
        ".kitsune-navigation headerbar, .kitsune-filter { padding-top: %dpx; }"
        ".player-shade { margin-top: %dpx; margin-bottom: %dpx; }"
        ".player-bg > button.pill { margin-bottom: %dpx; }"
        "dialog { margin-top: %dpx; }"
        "bottom-sheet > sheet, .kitsune-bottom-bar, .kitsune-filter { padding-bottom: %dpx; }"
        ".kitsune-release-viewport { margin-bottom: %dpx; }"
        ".kitsune-scroll-up, toast { margin-bottom: %dpx; }",
        top, top, bottom, bottom + 10, top, bottom, bottom, bottom + 18);
    gtk_css_provider_load_from_string (provider, css);
}
