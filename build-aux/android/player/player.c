// SPDX-License-Identifier: GPL-3.0-or-later
#include "player.h"
#include <gdk/android/gdkandroid.h>

static jobject
make_intent (JNIEnv *env, GdkAndroidToplevel *top, const char *url, int seconds)
{
    jobject activity = gdk_android_toplevel_get_activity (top);
    if (!activity) return NULL;
    jclass cls = (*env)->FindClass (env, "android/content/Intent");
    if (!cls) return NULL;
    jmethodID ctor = (*env)->GetMethodID (env, cls, "<init>", "()V");
    if (!ctor) return NULL;
    jobject intent = (*env)->NewObject (env, cls, ctor);
    if (!intent) return NULL;
    jmethodID set_class = (*env)->GetMethodID (env, cls, "setClassName",
        "(Landroid/content/Context;Ljava/lang/String;)Landroid/content/Intent;");
    if (!set_class) return NULL;
    jstring name = (*env)->NewStringUTF (env, "net.armatik.kitsune.PlayerActivity");
    if (!name || !(*env)->CallObjectMethod (env, intent, set_class, activity, name))
        return NULL;

    jmethodID put_url = (*env)->GetMethodID (env, cls, "putExtra",
        "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/Intent;");
    if (!put_url) return NULL;
    jstring key = (*env)->NewStringUTF (env, "url");
    if (!key) return NULL;
    glong length;
    g_autofree gunichar2 *text = g_utf8_to_utf16 (url, -1, NULL, &length, NULL);
    if (!text) return NULL;
    jstring stream = (*env)->NewString (env, text, length);
    if (!stream || !(*env)->CallObjectMethod (env, intent, put_url, key, stream))
        return NULL;

    jmethodID put_start = (*env)->GetMethodID (env, cls, "putExtra",
        "(Ljava/lang/String;I)Landroid/content/Intent;");
    if (!put_start) return NULL;
    key = (*env)->NewStringUTF (env, "seconds");
    if (!key) return NULL;
    return (*env)->CallObjectMethod (env, intent, put_start, key, (jint) seconds);
}

static void
on_return (GObject *source, GAsyncResult *result, gpointer data)
{
    g_autoptr(GTask) task = data;
    GError *error = NULL;
    jint code;
    if (!gdk_android_toplevel_launch_activity_for_result_finish (
            GDK_ANDROID_TOPLEVEL (source), result, &code, NULL, &error))
        g_task_return_error (task, error);
    else
        g_task_return_int (task, code);
}

void
kitsune_android_play_async (GdkSurface *surface, const char *url, int seconds,
                            GAsyncReadyCallback callback, gpointer data)
{
    GTask *task = g_task_new (surface, NULL, callback, data);
    GdkAndroidToplevel *top = GDK_ANDROID_TOPLEVEL (surface);
    JNIEnv *env = gdk_android_display_get_env (gdk_surface_get_display (surface));
    if ((*env)->PushLocalFrame (env, 16) == JNI_OK) {
        jobject intent = make_intent (env, top, url, seconds);
        if (intent && !(*env)->ExceptionCheck (env)) {
            gdk_android_toplevel_launch_activity_for_result_async (
                top, intent, NULL, on_return, task);
            (*env)->PopLocalFrame (env, NULL);
            return;
        }
        (*env)->PopLocalFrame (env, NULL);
    }
    (*env)->ExceptionClear (env);
    g_task_return_new_error_literal (task, G_IO_ERROR, G_IO_ERROR_FAILED,
                                     "Could not create player intent");
    g_object_unref (task);
}

int
kitsune_android_play_finish (GAsyncResult *result, GError **error)
{
    return g_task_propagate_int (G_TASK (result), error);
}
