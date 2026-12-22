// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <gdk/gdk.h>

void kitsune_android_play_async (GdkSurface *surface, const char *url, int seconds,
                                 GAsyncReadyCallback callback, gpointer data);
int kitsune_android_play_finish (GAsyncResult *result, GError **error);
