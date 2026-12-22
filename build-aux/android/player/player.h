// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <gdk/gdk.h>

gboolean kitsune_android_command (GdkSurface *surface, guint session, const char *command,
                                  double value, const char *uri);
