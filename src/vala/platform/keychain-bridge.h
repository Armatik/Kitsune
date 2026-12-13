/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef KITSUNE_KEYCHAIN_BRIDGE_H
#define KITSUNE_KEYCHAIN_BRIDGE_H

#include <stddef.h>

/* SecItem bridge over Security.framework. All functions are synchronous;
 * callers on Vala side wrap them with a cancellable timeout.
 * Return value: 0 on success, negative on failure.
 *   -2  item not found (load only)
 *   -1  other backend error
 * On success load_token writes a NUL-terminated copy of the token into
 * *out_token (caller frees with keychain_free) and sets *out_len.
 * token inputs are NUL-terminated C strings; embedded NULs are not supported
 * (tokens are base64/hex in practice). */
int keychain_load_token (const char *service, const char *account,
                         char **out_token, size_t *out_len);
int keychain_save_token (const char *service, const char *account,
                         const char *token);
int keychain_delete_token (const char *service, const char *account);
void keychain_free (char *pointer);

#endif /* KITSUNE_KEYCHAIN_BRIDGE_H */
