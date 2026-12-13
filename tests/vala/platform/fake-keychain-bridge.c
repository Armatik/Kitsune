/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Test-only stand-in for the Security.framework SecItem bridge so the
 * KeychainTokenStore logic can be exercised on Linux. Mirrors the real
 * bridge semantics (save upserts, load returns -2 when missing, delete is
 * idempotent) but stores tokens in memory only. No real Keychain claim. */
#include "keychain-bridge-stub.h"

#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#define MAX_ITEMS 16

static struct {
    char service[128];
    char account[128];
    char token[512];
} items[MAX_ITEMS];
static int item_count = 0;

static int
find_item (const char *service, const char *account)
{
    for (int i = 0; i < item_count; i++) {
        if (strcmp (items[i].service, service) == 0 &&
            strcmp (items[i].account, account) == 0) {
            return i;
        }
    }
    return -1;
}

int
keychain_load_token (const char *service, const char *account,
                     char **out_token, size_t *out_len)
{
    int index = find_item (service, account);
    *out_len = 0;
    if (index < 0) {
        *out_token = NULL;
        return -2;
    }
    *out_len = strlen (items[index].token);
    *out_token = malloc (*out_len + 1);
    if (*out_token == NULL) {
        return -1;
    }
    memcpy (*out_token, items[index].token, *out_len + 1);
    return 0;
}

int
keychain_save_token (const char *service, const char *account,
                     const char *token)
{
    int index = find_item (service, account);
    if (index < 0) {
        if (item_count >= MAX_ITEMS) {
            return -1;
        }
        index = item_count++;
    }
    snprintf (items[index].service, sizeof (items[index].service), "%s", service);
    snprintf (items[index].account, sizeof (items[index].account), "%s", account);
    snprintf (items[index].token, sizeof (items[index].token), "%s", token);
    return 0;
}

int
keychain_delete_token (const char *service, const char *account)
{
    int index = find_item (service, account);
    if (index < 0) {
        return 0; /* idempotent clear, like Python keyring */
    }
    items[index] = items[--item_count];
    return 0;
}

void
keychain_free (char *pointer)
{
    free (pointer);
}
