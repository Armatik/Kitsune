// SPDX-License-Identifier: GPL-3.0-or-later
#include "player.h"
#include <gdk/android/gdkandroid.h>

gboolean
kitsune_android_command (GdkSurface *surface, guint session, const char *command,
                         double value, const char *uri)
{
    JNIEnv *env = gdk_android_display_get_env (gdk_surface_get_display (surface));
    if ((*env)->PushLocalFrame (env, 12) != JNI_OK) {
        (*env)->ExceptionClear (env);
        return FALSE;
    }
    gboolean sent = FALSE;
    jobject activity = gdk_android_toplevel_get_activity (GDK_ANDROID_TOPLEVEL (surface));
    if (!activity) goto done;
    jclass cls = (*env)->GetObjectClass (env, activity);
    if (!cls) goto done;
    jmethodID getter = (*env)->GetMethodID (env, cls, "getApplication", "()Landroid/app/Application;");
    if (!getter) goto done;
    jobject app = (*env)->CallObjectMethod (env, activity, getter);
    if (!app || (*env)->ExceptionCheck (env)) goto done;
    cls = (*env)->GetObjectClass (env, app);
    if (!cls) goto done;
    jmethodID send = (*env)->GetMethodID (env, cls, "playerCommand",
        "(Landroid/app/Activity;ILjava/lang/String;DLjava/lang/String;)V");
    if (!send) goto done;
    jstring action = (*env)->NewStringUTF (env, command);
    if (!action) goto done;
    jstring stream = NULL;
    if (uri) {
        glong length;
        g_autofree gunichar2 *text = g_utf8_to_utf16 (uri, -1, NULL, &length, NULL);
        if (!text) goto done;
        stream = (*env)->NewString (env, text, length);
        if (!stream) goto done;
    }
    (*env)->CallVoidMethod (env, app, send, activity, (jint)session, action, value, stream);
    sent = !(*env)->ExceptionCheck (env);
done:
    (*env)->ExceptionClear (env);
    (*env)->PopLocalFrame (env, NULL);
    return sent;
}

// GlibContext.runOnMain serializes these notifications with GTK navigation.
extern void kitsune_android_report (guint session, gint state, double position,
                                    double duration, double buffered);

JNIEXPORT void JNICALL
Java_net_armatik_kitsune_VideoLayer_report (JNIEnv *env, jclass cls, jint session,
                                             jint state, jdouble position,
                                             jdouble duration, jdouble buffered)
{
    kitsune_android_report (session, state, position, duration, buffered);
}
