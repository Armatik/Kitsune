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
            return "Password for '%s' on '%s'".printf (username, service);
        }

        public async string? load () throws TokenStoreError {
            try {
                return yield Secret.password_lookupv (schema, lookup_attributes (), null);
            } catch (Error error) {
                throw new TokenStoreError.BACKEND ("Secret Service load failed: %s", error.message);
            }
        }

        public async void save (string token) throws TokenStoreError {
            try {
                yield Secret.password_storev (schema,
                                              save_attributes (),
                                              Secret.COLLECTION_DEFAULT,
                                              item_label (),
                                              token,
                                              null);
            } catch (Error error) {
                throw new TokenStoreError.BACKEND ("Secret Service save failed: %s", error.message);
            }
        }

        public async void clear () throws TokenStoreError {
            try {
                yield Secret.password_clearv (schema, lookup_attributes (), null);
            } catch (Error error) {
                throw new TokenStoreError.BACKEND ("Secret Service clear failed: %s", error.message);
            }
        }
    }
}
