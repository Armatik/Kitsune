/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "keychain-bridge.h"

#include <Security/Security.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>

static CFDictionaryRef
make_query (CFStringRef service, CFStringRef account)
{
	const void *keys[] = { kSecClass, kSecAttrService, kSecAttrAccount,
	                       kSecUseAuthenticationUI, kSecAttrAccessible };
	const void *values[] = { kSecClassGenericPassword, service, account,
	                         kSecUseAuthenticationUIAllow,
	                         kSecAttrAccessibleWhenUnlocked };
	return CFDictionaryCreate (kCFAllocatorDefault, keys, values, 5,
	                           &kCFTypeDictionaryKeyCallBacks,
	                           &kCFTypeDictionaryValueCallBacks);
}

int
keychain_load_token (const char *service, const char *account,
                     char **out_token, size_t *out_len)
{
	CFStringRef cf_service = CFStringCreateWithCString (kCFAllocatorDefault,
	                                                    service, kCFStringEncodingUTF8);
	CFStringRef cf_account = CFStringCreateWithCString (kCFAllocatorDefault,
	                                                    account, kCFStringEncodingUTF8);
	CFDictionaryRef query = NULL;
	CFTypeRef result = NULL;
	OSStatus status;

	*out_token = NULL;
	*out_len = 0;
	if (cf_service == NULL || cf_account == NULL) {
		status = errSecAllocate;
		goto done;
	}
	query = make_query (cf_service, cf_account);
	if (query == NULL) {
		status = errSecAllocate;
		goto done;
	}
	status = SecItemCopyMatching (query, &result);
	if (status == errSecItemNotFound) {
		status = 0;
		goto done;
	}
	if (status != errSecSuccess || result == NULL) {
		goto done;
	}
	if (CFGetTypeID (result) != CFDataGetTypeID ()) {
		CFRelease (result);
		status = errSecInvalidPointer;
		goto done;
	}
	CFDataRef data = (CFDataRef) result;
	*out_len = CFDataGetLength (data);
	*out_token = malloc (*out_len + 1);
	if (*out_token == NULL) {
		CFRelease (result);
		status = errSecAllocate;
		goto done;
	}
	memcpy (*out_token, CFDataGetBytePtr (data), *out_len);
	(*out_token)[*out_len] = '\0';
	status = 0;

done:
	if (query != NULL) CFRelease (query);
	if (cf_account != NULL) CFRelease (cf_account);
	if (cf_service != NULL) CFRelease (cf_service);
	if (result != NULL) CFRelease (result);
	return status == errSecSuccess ? 0 : (status == errSecItemNotFound ? -2 : -1);
}

int
keychain_save_token (const char *service, const char *account,
                     const char *token)
{
	CFStringRef cf_service = CFStringCreateWithCString (kCFAllocatorDefault,
	                                                    service, kCFStringEncodingUTF8);
	CFStringRef cf_account = CFStringCreateWithCString (kCFAllocatorDefault,
	                                                    account, kCFStringEncodingUTF8);
	CFDictionaryRef query = NULL;
	const void *attr_keys[] = { kSecValueData };
	const void *attr_values[] = {
		CFDataCreate (kCFAllocatorDefault,
		              (const UInt8 *) token, (CFIndex) strlen (token))
	};
	CFDictionaryRef attributes =
		CFDictionaryCreate (kCFAllocatorDefault, attr_keys, attr_values, 1,
		                    &kCFTypeDictionaryKeyCallBacks,
		                    &kCFTypeDictionaryValueCallBacks);
	OSStatus status;

	if (cf_service == NULL || cf_account == NULL) {
		status = errSecAllocate;
		goto done;
	}
	query = make_query (cf_service, cf_account);
	if (query == NULL || attributes == NULL) {
		status = errSecAllocate;
		goto done;
	}
	status = SecItemCopyMatching (query, NULL);
	if (status == errSecSuccess) {
		status = SecItemUpdate (query, attributes);
	} else if (status == errSecItemNotFound) {
		status = SecItemAdd (query, NULL);
		if (status == errSecDuplicateItem) {
			/* A concurrent writer beat us to the Add; fall back to Update. */
			status = SecItemUpdate (query, attributes);
		}
	}

done:
	if (attributes != NULL) CFRelease (attributes);
	if (query != NULL) CFRelease (query);
	if (cf_account != NULL) CFRelease (cf_account);
	if (cf_service != NULL) CFRelease (cf_service);
	return status == errSecSuccess ? 0 : -1;
}

int
keychain_delete_token (const char *service, const char *account)
{
	CFStringRef cf_service = CFStringCreateWithCString (kCFAllocatorDefault,
	                                                    service, kCFStringEncodingUTF8);
	CFStringRef cf_account = CFStringCreateWithCString (kCFAllocatorDefault,
	                                                    account, kCFStringEncodingUTF8);
	CFDictionaryRef query = NULL;
	OSStatus status;

	if (cf_service == NULL || cf_account == NULL) {
		status = errSecAllocate;
		goto done;
	}
	query = make_query (cf_service, cf_account);
	if (query == NULL) {
		status = errSecAllocate;
		goto done;
	}
	status = SecItemDelete (query);
	if (status == errSecItemNotFound) {
		status = errSecSuccess; /* idempotent clear, like Python keyring */
	}

done:
	if (query != NULL) CFRelease (query);
	if (cf_account != NULL) CFRelease (cf_account);
	if (cf_service != NULL) CFRelease (cf_service);
	return status == errSecSuccess ? 0 : -1;
}

void
keychain_free (char *pointer)
{
	free (pointer);
}
