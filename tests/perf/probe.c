// SPDX-License-Identifier: GPL-3.0-or-later
// Test-only, injected into the child process. Do not force idle windows to redraw.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <gtk/gtk.h>
#include <stdio.h>

static void mark(const char *event) {
    fprintf(stderr, "TRACE %s %" G_GINT64_FORMAT "\n", event, g_get_monotonic_time());
}

static void painting(GdkFrameClock *clock, gpointer unused) {
    mark("begin");
}

static void painted(GdkFrameClock *clock, gpointer unused) {
    mark("paint");
}

static gboolean pulse(gpointer unused) {
    static gint64 previous;
    static gboolean connected;
    gint64 now = g_get_monotonic_time();
    if (previous && now - previous >= 16000)
        fprintf(stderr, "TRACE gap %" G_GINT64_FORMAT " %" G_GINT64_FORMAT "\n", now, now - previous);
    previous = now;
    if (!connected && gtk_is_initialized()) {
        GListModel *windows = gtk_window_get_toplevels();
        for (guint i = 0; i < g_list_model_get_n_items(windows); ++i) {
            GtkWidget *w = g_list_model_get_item(windows, i);
            GdkFrameClock *clock = gtk_widget_get_frame_clock(w);
            if (clock && GTK_IS_APPLICATION_WINDOW(w)) {
                g_signal_connect(clock, "before-paint", G_CALLBACK(painting), NULL);
                g_signal_connect(clock, "after-paint", G_CALLBACK(painted), NULL);
                connected = TRUE;
            }
            g_object_unref(w);
            if (connected) break;
        }
    }
    return G_SOURCE_CONTINUE;
}

int g_application_run(GApplication *app, int argc, char **argv) {
    typeof(g_application_run) *run = dlsym(RTLD_NEXT, "g_application_run");
    g_timeout_add_full(G_PRIORITY_HIGH, 4, pulse, NULL, NULL);
    return run(app, argc, argv);
}

void gtk_list_box_append(GtkListBox *box, GtkWidget *child) {
    static typeof(gtk_list_box_append) *append;
    if (!append) append = dlsym(RTLD_NEXT, "gtk_list_box_append");
    append(box, child);
    if (!g_strcmp0(gtk_buildable_get_buildable_id(GTK_BUILDABLE(box)), "episodes_list"))
        mark("row");
}

void gtk_flow_box_append(GtkFlowBox *box, GtkWidget *child) {
    static typeof(gtk_flow_box_append) *append;
    if (!append) append = dlsym(RTLD_NEXT, "gtk_flow_box_append");
    append(box, child);
    if (!g_strcmp0(gtk_buildable_get_buildable_id(GTK_BUILDABLE(box)), "episodes_grid"))
        mark("row");
}
