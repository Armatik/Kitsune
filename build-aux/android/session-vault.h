// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <gio/gio.h>

void kitsune_vault_async (const char *action, const char *token,
                          GAsyncReadyCallback callback, gpointer data);
char *kitsune_vault_finish (GAsyncResult *result, GError **error);
