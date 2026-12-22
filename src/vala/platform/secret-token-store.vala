// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class SecretTokenStore : Object, TokenStore {
        public const string DEFAULT_SERVICE = "net.armatik.Kitsune";
        public const string DEFAULT_USERNAME = "session";
        private const string APPLICATION = "Python keyring library";

        public Secret.Schema schema;
        private string service;
        private string username;

        public SecretTokenStore (string service = DEFAULT_SERVICE, string username = DEFAULT_USERNAME) {
            this.service = service;
            this.username = username;
            var schema_attributes = new HashTable<string, Secret.SchemaAttributeType> (str_hash, str_equal);
            schema_attributes.insert ("service", Secret.SchemaAttributeType.STRING);
            schema_attributes.insert ("username", Secret.SchemaAttributeType.STRING);
            schema_attributes.insert ("application", Secret.SchemaAttributeType.STRING);
            schema = new Secret.Schema.newv ("org.freedesktop.Secret.Generic",
                                             Secret.SchemaFlags.DONT_MATCH_NAME,
                                             schema_attributes);
        }

        public HashTable<string, string> lookup_attributes () {
            var attributes = new HashTable<string, string> (str_hash, str_equal);
            attributes.insert ("service", service);
            attributes.insert ("username", username);
            return attributes;
        }

        public HashTable<string, string> save_attributes () {
            var attributes = lookup_attributes ();
            attributes.insert ("application", APPLICATION);
            return attributes;
        }

        public string item_label () {
            return _("Password for '%s' on '%s'").printf (username, service);
        }

        private TimeoutSource arm_operation_timeout (Cancellable cancellable) {
            var timeout = new TimeoutSource (5000);
            timeout.set_callback (() => {
                cancellable.cancel ();
                return Source.REMOVE;
            });
            timeout.attach (MainContext.get_thread_default ());
            return timeout;
        }

        // Python keyring uses the default collection and omits xdg:schema.
        // Match both formats, including old entries without application, but
        // never access another application's value or modify its item.
        private async GenericArray<Secret.Item>? matching_items (Cancellable cancellable) throws Error {
            // Let libsecret choose the backend. The Flatpak file backend
            // owns a separate vault and must use the password API throughout.
            var matches = yield Secret.password_searchv (schema, lookup_attributes (),
                Secret.SearchFlags.NONE, cancellable);
            var result = new GenericArray<Secret.Item> ();
            if (matches == null) {
                return result;
            }
            var first = matches.data as Secret.Item;
            if (first == null) {
                return null;
            }
            var collection = yield Secret.Collection.for_alias (first.get_service (), Secret.COLLECTION_DEFAULT,
                Secret.CollectionFlags.NONE, cancellable);
            if (collection != null) {
                var items = yield collection.search (schema, lookup_attributes (),
                    Secret.SearchFlags.ALL | Secret.SearchFlags.UNLOCK, cancellable);
                foreach (var item in items) {
                    var attributes = item.get_attributes ();
                    var application = attributes.lookup ("application");
                    if (application == null || application == APPLICATION) {
                        result.add (item);
                    }
                }
            }
            // Overlapping saves must agree on which existing item to keep.
            if (result.length > 1) {
                result.sort ((a, b) => strcmp (a.get_object_path (), b.get_object_path ()));
            }
            return result;
        }

        private async void remove_items (GenericArray<Secret.Item> items, uint start,
                                         Cancellable cancellable) throws Error {
            for (uint i = start; i < items.length; i++) {
                if (!yield items.get (i).delete (cancellable)) {
                    throw new IOError.FAILED ("Could not remove account credentials");
                }
            }
        }

        public async string? load () throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = arm_operation_timeout (cancellable);
            try {
                var items = yield matching_items (cancellable);
                if (items == null) {
                    return yield Secret.password_lookupv (schema, lookup_attributes (), cancellable);
                }
                if (items.length == 0) {
                    return null;
                }
                if (items.length > 1) {
                    throw new IOError.FAILED ("Ambiguous account credentials");
                }
                var secret = yield items.get (0).retrieve_secret (cancellable);
                return secret == null ? null : secret.get_text ();
            } catch (IOError.CANCELLED error) {
                throw new TokenStoreError.TIMEOUT ("Secret Service load timed out");
            } catch (Error error) {
                throw new TokenStoreError.BACKEND ("Secret Service load failed: %s", error.message);
            } finally {
                timeout.destroy ();
            }
        }

        public async void save (string token) throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = arm_operation_timeout (cancellable);
            try {
                var items = yield matching_items (cancellable);
                if (items == null || items.length == 0) {
                    if (!yield Secret.password_storev (schema, save_attributes (), Secret.COLLECTION_DEFAULT,
                                                       item_label (), token, cancellable)) {
                        throw new IOError.FAILED ("Could not create account credentials");
                    }
                    return;
                }
                // Updating in place preserves the original metadata. Creating
                // with REPLACE can leave Python's untyped item alongside a
                // new typed item, making the next lookup order-dependent.
                var value = new Secret.Value (token, -1, "text/plain");
                if (!yield items.get (0).set_secret (value, cancellable)) {
                    throw new IOError.FAILED ("Could not update account credentials");
                }
                yield remove_items (items, 1, cancellable);
            } catch (IOError.CANCELLED error) {
                throw new TokenStoreError.TIMEOUT ("Secret Service save timed out");
            } catch (Error error) {
                throw new TokenStoreError.BACKEND ("Secret Service save failed: %s", error.message);
            } finally {
                timeout.destroy ();
            }
        }

        public async void clear () throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = arm_operation_timeout (cancellable);
            try {
                var items = yield matching_items (cancellable);
                if (items == null) {
                    yield Secret.password_clearv (schema, lookup_attributes (), cancellable);
                    return;
                }
                yield remove_items (items, 0, cancellable);
            } catch (IOError.CANCELLED error) {
                throw new TokenStoreError.TIMEOUT ("Secret Service clear timed out");
            } catch (Error error) {
                throw new TokenStoreError.BACKEND ("Secret Service clear failed: %s", error.message);
            } finally {
                timeout.destroy ();
            }
        }
    }
}
