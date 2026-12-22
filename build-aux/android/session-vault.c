// SPDX-License-Identifier: GPL-3.0-or-later
#include "session-vault.h"
#include <gdk/android/gdkandroid.h>
#include <string.h>

// The process owns the Application and its single vault, never an Activity.
static jobject vault;
static jmethodID submit;
static GHashTable *pending;
static guint sequence;

JNIEXPORT void JNICALL
Java_net_armatik_kitsune_SessionVault_bind (JNIEnv *env, jobject self)
{
    jclass cls = (*env)->GetObjectClass (env, self);
    submit = (*env)->GetMethodID (env, cls, "submit", "(ILjava/lang/String;[B)V");
    if (submit) vault = (*env)->NewGlobalRef (env, self);
}

static gboolean
expire_request (gpointer data)
{
    GTask *task = g_hash_table_lookup (pending, data);
    g_hash_table_steal (pending, data);
    g_task_return_new_error (task, G_IO_ERROR, G_IO_ERROR_TIMED_OUT, "Session vault timed out");
    g_object_unref (task);
    return G_SOURCE_REMOVE;
}

void
kitsune_vault_async (const char *action, const char *token, GAsyncReadyCallback callback, gpointer data)
{
    g_autoptr(GTask) task = g_task_new (NULL, NULL, callback, data);
    JNIEnv *env = gdk_android_display_get_env (gdk_display_get_default ());
    if (!vault || (*env)->PushLocalFrame (env, 4) != JNI_OK) goto failed;
    jstring operation = (*env)->NewStringUTF (env, action);
    if (!operation) goto pop_failed;
    jbyteArray bytes = NULL;
    if (token) {
        gsize length = strlen (token);
        if (length > 65536) goto pop_failed;
        bytes = (*env)->NewByteArray (env, length);
        if (!bytes) goto pop_failed;
        (*env)->SetByteArrayRegion (env, bytes, 0, length, (const jbyte *) token);
        if ((*env)->ExceptionCheck (env)) goto pop_failed;
    }
    guint id = ++sequence;
    (*env)->CallVoidMethod (env, vault, submit, (jint) id, operation, bytes);
    if ((*env)->ExceptionCheck (env)) goto pop_failed;
    (*env)->PopLocalFrame (env, NULL);
    if (!pending) pending = g_hash_table_new (g_direct_hash, g_direct_equal);
    guint timer = g_timeout_add (5000, expire_request, GUINT_TO_POINTER (id));
    g_task_set_task_data (task, GUINT_TO_POINTER (timer), NULL);
    g_hash_table_insert (pending, GUINT_TO_POINTER (id), g_steal_pointer (&task));
    return;

pop_failed:
    (*env)->PopLocalFrame (env, NULL);
failed:
    (*env)->ExceptionClear (env);
    g_task_return_new_error (task, G_IO_ERROR, G_IO_ERROR_FAILED, "Session vault unavailable");
}

// Called on the GTK thread. Ignore a late completion after the caller timed out.
JNIEXPORT void JNICALL
Java_net_armatik_kitsune_SessionVault_complete (JNIEnv *env, jclass cls, jint id,
                                                jboolean success, jbyteArray result)
{
    gpointer key = GUINT_TO_POINTER ((guint) id);
    g_autoptr(GTask) task = g_hash_table_lookup (pending, key);
    if (!task) return;
    g_hash_table_steal (pending, key);
    g_source_remove (GPOINTER_TO_UINT (g_task_get_task_data (task)));
    g_autofree char *token = NULL;
    if (success && result) {
        jsize length = (*env)->GetArrayLength (env, result);
        token = g_malloc0 (length + 1);
        (*env)->GetByteArrayRegion (env, result, 0, length, (jbyte *) token);
        success = !(*env)->ExceptionCheck (env) && length > 0 && g_utf8_validate (token, length, NULL);
        (*env)->ExceptionClear (env);
    }
    if (success)
        g_task_return_pointer (task, g_steal_pointer (&token), g_free);
    else
        g_task_return_new_error (task, G_IO_ERROR, G_IO_ERROR_FAILED, "Session vault operation failed");
}

char *
kitsune_vault_finish (GAsyncResult *result, GError **error)
{
    return g_task_propagate_pointer (G_TASK (result), error);
}
