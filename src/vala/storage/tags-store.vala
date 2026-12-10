// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class Tag : Object {
        public string id { get; construct; }
        public string name { get; construct; }
        public string icon_type { get; construct; }
        public string icon_value { get; construct; }
        public bool builtin { get; construct; }
        public int order { get; construct; }
        private int[] stored_releases;
        private Json.Node extra_node;

        public Tag (string id, string name, string icon_type, string icon_value,
                    bool builtin, int order, int[] releases, Json.Node? extra_fields = null) {
            Object (id: id, name: name, icon_type: icon_type, icon_value: icon_value,
                    builtin: builtin, order: order);
            this.stored_releases = releases;
            if (extra_fields == null) {
                extra_node = new Json.Node (Json.NodeType.OBJECT);
                extra_node.set_object (new Json.Object ());
            } else {
                extra_node = StorageJson.deep_copy (extra_fields);
            }
        }

        public int[] get_releases () {
            int[] result = {};
            foreach (var release_id in stored_releases) {
                result += release_id;
            }
            return result;
        }

        public bool contains_release (int release_id) {
            foreach (var existing in stored_releases) {
                if (existing == release_id) {
                    return true;
                }
            }
            return false;
        }

        public string? color {
            owned get { return JsonUtils.nullable_string_member (extra_node.get_object (), "color"); }
        }

        public Json.Node extra_fields {
            owned get { return StorageJson.deep_copy (extra_node); }
        }

        public Tag with_releases (int[] releases) {
            return new Tag (id, name, icon_type, icon_value, builtin, order, releases, extra_node);
        }

        internal Tag copy () {
            return with_releases (get_releases ());
        }

        internal Json.Object to_json () {
            var object = StorageJson.deep_copy (extra_node).get_object ();
            object.set_string_member ("id", id);
            object.set_string_member ("name", name);
            object.set_string_member ("icon_type", icon_type);
            object.set_string_member ("icon_value", icon_value);
            object.set_boolean_member ("builtin", builtin);
            object.set_int_member ("order", order);
            var array = new Json.Array ();
            foreach (var release_id in stored_releases) {
                array.add_int_element (release_id);
            }
            object.set_array_member ("releases", array);
            return object;
        }
    }

    public class TagsSnapshot : Object {
        private Tag[] stored_tags;
        private Json.Node extra_node;

        public TagsSnapshot (Tag[] tags, Json.Node? extra_fields = null) {
            stored_tags = new Tag[0];
            foreach (var tag in tags) {
                stored_tags += tag.copy ();
            }
            if (extra_fields == null) {
                extra_node = new Json.Node (Json.NodeType.OBJECT);
                extra_node.set_object (new Json.Object ());
            } else {
                extra_node = StorageJson.deep_copy (extra_fields);
            }
        }

        public TagsSnapshot.empty () {
            this (new Tag[0]);
        }

        public int size { get { return stored_tags.length; } }

        public Tag[] get_tags () {
            var result = new Tag[0];
            foreach (var tag in stored_tags) {
                result += tag.copy ();
            }
            return result;
        }

        public Tag? find (string tag_id) {
            foreach (var tag in stored_tags) {
                if (tag.id == tag_id) {
                    return tag.copy ();
                }
            }
            return null;
        }

        public Json.Node extra_fields {
            owned get { return StorageJson.deep_copy (extra_node); }
        }

        internal Json.Object to_json () {
            var root = StorageJson.deep_copy (extra_node).get_object ();
            var array = new Json.Array ();
            foreach (var tag in stored_tags) {
                array.add_object_element (tag.to_json ());
            }
            root.set_array_member ("tags", array);
            return root;
        }

        public TagsSnapshot with_tag (Tag tag) {
            var result = new Tag[0];
            bool replaced = false;
            foreach (var existing in stored_tags) {
                if (existing.id == tag.id) {
                    result += tag.copy ();
                    replaced = true;
                } else {
                    result += existing.copy ();
                }
            }
            if (!replaced) {
                result += tag.copy ();
            }
            return new TagsSnapshot (result, extra_node);
        }

        public TagsSnapshot without_tag (string tag_id) {
            var result = new Tag[0];
            foreach (var existing in stored_tags) {
                if (existing.id != tag_id) {
                    result += existing.copy ();
                }
            }
            return new TagsSnapshot (result, extra_node);
        }

        public TagsSnapshot create_tag (string name, string icon_type, string icon_value) {
            string id = "";
            do {
                id = "%08x".printf (GLib.Random.next_int ());
            } while (find (id) != null);
            var tag = new Tag (id, name, icon_type, icon_value, false, size, new int[0]);
            return with_tag (tag);
        }

        public TagsSnapshot? delete_tag (string tag_id) {
            var tag = find (tag_id);
            if (tag == null || tag.builtin) {
                return null;
            }
            return without_tag (tag_id);
        }

        public TagsSnapshot? add_release (string tag_id, int release_id) {
            var tag = find (tag_id);
            if (tag == null || tag.contains_release (release_id)) {
                return null;
            }
            var releases = tag.get_releases ();
            releases += release_id;
            return with_tag (tag.with_releases (releases));
        }

        public TagsSnapshot? remove_release (string tag_id, int release_id) {
            var tag = find (tag_id);
            if (tag == null || !tag.contains_release (release_id)) {
                return null;
            }
            var releases = new int[0];
            foreach (var existing in tag.get_releases ()) {
                if (existing != release_id) {
                    releases += existing;
                }
            }
            return with_tag (tag.with_releases (releases));
        }

        public TagsSnapshot? toggle_favorite (int release_id, out bool new_state) {
            new_state = false;
            var favorites = find ("favorites");
            if (favorites == null) {
                return null;
            }
            if (favorites.contains_release (release_id)) {
                new_state = false;
                return remove_release ("favorites", release_id);
            }
            new_state = true;
            return add_release ("favorites", release_id);
        }

        public Tag[] tags_for_release (int release_id) {
            var result = new Tag[0];
            foreach (var tag in stored_tags) {
                if (tag.contains_release (release_id)) {
                    result += tag.copy ();
                }
            }
            return result;
        }

        public int[] release_ids_for_tag (string tag_id) {
            var tag = find (tag_id);
            return tag == null ? new int[0] : tag.get_releases ();
        }

        public bool is_favorited (int release_id) {
            var favorites = find ("favorites");
            return favorites != null && favorites.contains_release (release_id);
        }
    }

    public class TagsLoadResult : Object {
        public TagsSnapshot? snapshot { get; construct; }
        public StorageStatus status { get; construct; }
        public bool can_write { get; construct; }
        public bool sync_blocked { get; construct; }
        public string? warning { get; construct; }

        internal TagsLoadResult (TagsSnapshot? snapshot, StorageStatus status,
                                 bool can_write, bool sync_blocked, string? warning = null) {
            Object (snapshot: snapshot, status: status, can_write: can_write,
                    sync_blocked: sync_blocked, warning: warning);
        }
    }

    public class TagsStore : Object {
        private GLib.File target;
        private AtomicFileWriter writer;

        public TagsStore (GLib.File target, AtomicFileWriter? writer = null) {
            this.target = target;
            this.writer = writer ?? new AtomicFileWriter ();
        }

        public static TagsLoadResult load (GLib.File target) {
            return new TagsStore (target).load_store ();
        }

        public static Tag[] builtin_defaults () {
            string[] ids = {"favorites", "watching", "watched", "planned", "postponed", "abandoned"};
            string[] names = {"Favorites", "Watching", "Watched", "Planned", "Postponed", "Abandoned"};
            string[] icons = {"⭐", "🎬", "🏁", "📋", "⏳", "🪦"};
            string[] colors = {"#e5a50a", "#dc8add", "#26a269", "#1c71d8", "#c64600", "#c01c28"};
            var result = new Tag[0];
            for (int index = 0; index < ids.length; index++) {
                var extra = new Json.Object ();
                extra.set_string_member ("color", colors[index]);
                result += new Tag (ids[index], names[index], "emoji", icons[index],
                                   true, index, new int[0], JsonUtils.node_from_object (extra));
            }
            return result;
        }

        public static TagsSnapshot builtin_defaults_snapshot () {
            return new TagsSnapshot (builtin_defaults ());
        }

        private TagsLoadResult blocked (StorageStatus status, string? warning) {
            return new TagsLoadResult (builtin_defaults_snapshot (), status, false, true, warning);
        }

        private TagsLoadResult recover_corrupt (string detail) {
            try {
                var preserved = CorruptionQuarantine.preserve (target);
                return blocked (StorageStatus.CORRUPT,
                    "Corrupt tags were preserved as %s: %s".printf (preserved.get_path (), detail));
            } catch (GLib.Error error) {
                return new TagsLoadResult (null, StorageStatus.IO_ERROR, false, true,
                    "Could not quarantine corrupt tags: %s".printf (error.message));
            }
        }

        internal TagsLoadResult load_store () {
            try {
                target.query_info (GLib.FileAttribute.STANDARD_TYPE, GLib.FileQueryInfoFlags.NONE);
            } catch (GLib.Error error) {
                bool missing = error is GLib.IOError && error.code == GLib.IOError.NOT_FOUND;
                if (!missing) {
                    return new TagsLoadResult (null, StorageStatus.IO_ERROR, false, true, error.message);
                }
                try {
                    if (CorruptionQuarantine.exists (target)) {
                        return blocked (StorageStatus.CORRUPT,
                            "Tags remain blocked until explicit recovery after corruption");
                    }
                } catch (GLib.Error quarantine_error) {
                    return new TagsLoadResult (null, StorageStatus.IO_ERROR, false, true,
                        quarantine_error.message);
                }
                return new TagsLoadResult (builtin_defaults_snapshot (), StorageStatus.MISSING, true, false);
            }

            uint8[] contents;
            string etag;
            try {
                target.load_contents (null, out contents, out etag);
            } catch (GLib.Error error) {
                return new TagsLoadResult (null, StorageStatus.IO_ERROR, false, true, error.message);
            }
            Json.Node root;
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (((string) contents).substring (0, contents.length));
                root = parser.get_root ().copy ();
            } catch (GLib.Error error) {
                return recover_corrupt (error.message);
            }
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                return recover_corrupt ("Expected a JSON object");
            }
            var object = root.get_object ();
            var tags_node = object.has_member ("tags") ? object.get_member ("tags") : null;
            if (tags_node == null || tags_node.get_node_type () != Json.NodeType.ARRAY) {
                return recover_corrupt ("Missing or invalid tags array");
            }

            var parsed = new Tag[0];
            var array = tags_node.get_array ();
            for (uint index = 0; index < array.get_length (); index++) {
                var element = array.get_element (index);
                if (element.get_node_type () != Json.NodeType.OBJECT) {
                    return recover_corrupt ("Tag entry is not an object");
                }
                var tag_object = element.get_object ();
                if (!JsonUtils.has_type (tag_object, "id", typeof (string))) {
                    return recover_corrupt ("Tag entry has no string id");
                }
                parsed += parse_tag (tag_object);
            }

            bool migrated = false;
            var defaults = builtin_defaults ();
            // Insert missing builtins at their default order index (Python
            // list.insert clamps at the end).
            foreach (var builtin in defaults) {
                bool found = false;
                foreach (var tag in parsed) {
                    if (tag.id == builtin.id) {
                        found = true;
                        break;
                    }
                }
                if (!found) {
                    parsed = insert_at (parsed, int.min (builtin.order, parsed.length), builtin);
                    migrated = true;
                }
            }
            // Builtin presentation is app-managed in both directions; user
            // presentation and every releases list are never touched.
            for (int index = 0; index < parsed.length; index++) {
                var tag = parsed[index];
                if (!tag.builtin) {
                    continue;
                }
                Tag? latest = null;
                foreach (var builtin in defaults) {
                    if (builtin.id == tag.id) {
                        latest = builtin;
                        break;
                    }
                }
                if (latest == null) {
                    continue;
                }
                if (tag.name != latest.name || tag.icon_type != latest.icon_type ||
                    tag.icon_value != latest.icon_value || tag.order != latest.order ||
                    tag.color != latest.color) {
                    var extra = tag.extra_fields.get_object ();
                    extra.set_string_member ("color", latest.color);
                    parsed[index] = new Tag (tag.id, latest.name, latest.icon_type,
                        latest.icon_value, true, latest.order, tag.get_releases (),
                        JsonUtils.node_from_object (extra));
                    migrated = true;
                }
            }

            var root_extra = StorageJson.deep_copy (root).get_object ();
            root_extra.remove_member ("tags");
            return new TagsLoadResult (
                new TagsSnapshot (parsed, JsonUtils.node_from_object (root_extra)),
                migrated ? StorageStatus.MIGRATED : StorageStatus.READY, true, false);
        }

        private static Tag parse_tag (Json.Object object) {
            var extra = StorageJson.deep_copy (JsonUtils.node_from_object (object)).get_object ();
            string[] known = {"id", "name", "icon_type", "icon_value", "builtin", "order", "releases"};
            foreach (var name in known) {
                extra.remove_member (name);
            }
            bool builtin = JsonUtils.bool_member (object, "builtin");
            int[] releases = {};
            var releases_array = JsonUtils.array_member (object, "releases");
            if (releases_array != null) {
                for (uint index = 0; index < releases_array.get_length (); index++) {
                    var element = releases_array.get_element (index);
                    if (element.get_node_type () == Json.NodeType.VALUE &&
                        element.get_value_type () == typeof (int64)) {
                        releases += (int) element.get_int ();
                    }
                }
            }
            return new Tag (
                JsonUtils.string_member (object, "id"),
                JsonUtils.string_member (object, "name"),
                JsonUtils.string_member (object, "icon_type"),
                JsonUtils.string_member (object, "icon_value"),
                builtin,
                JsonUtils.int_member (object, "order"),
                releases,
                JsonUtils.node_from_object (extra));
        }

        private static Tag[] insert_at (Tag[] tags, int index, Tag tag) {
            var result = new Tag[0];
            for (int position = 0; position < tags.length; position++) {
                if (position == index) {
                    result += tag;
                }
                result += tags[position];
            }
            if (index >= tags.length) {
                result += tag;
            }
            return result;
        }

        public void save (TagsSnapshot snapshot) throws GLib.Error {
            var state = load_store ();
            if (!state.can_write) {
                throw new GLib.IOError.PERMISSION_DENIED (state.warning ?? "Tags are read-only");
            }
            write_snapshot (snapshot);
        }

        // Recovery may only write when no live file sits at the target. GLib's
        // query_info()/query_exists() do not surface a symlink's follow error
        // (a broken link and a link loop both report SYMBOLIC_LINK), so resolve
        // the link chain explicitly: a final NOT_FOUND means missing, any other
        // stat error propagates, and a loop is rejected before any write.
        private static bool recovery_target_is_missing (GLib.File target) throws GLib.Error {
            var current = target;
            for (int hop = 0; hop < 40; hop++) {
                GLib.FileInfo info;
                try {
                    info = current.query_info (
                        GLib.FileAttribute.STANDARD_TYPE + "," + GLib.FileAttribute.STANDARD_SYMLINK_TARGET,
                        GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                } catch (GLib.Error error) {
                    if (error is GLib.IOError && error.code == GLib.IOError.NOT_FOUND) {
                        return true;
                    }
                    throw error;
                }
                if (info.get_file_type () != GLib.FileType.SYMBOLIC_LINK) {
                    return false;
                }
                var link = info.get_symlink_target ();
                if (link == null || link.length == 0) {
                    throw new GLib.IOError.FAILED ("Symbolic link has no target");
                }
                var parent = current.get_parent ();
                if (parent == null) {
                    throw new GLib.IOError.FAILED ("Store path has no parent directory");
                }
                current = parent.resolve_relative_path (link);
            }
            throw new GLib.IOError.FAILED ("Too many levels of symbolic links");
        }

        // Explicit caller-confirmed recovery: fresh builtins with empty
        // releases. Quarantine files are preserved; ordinary save() stays
        // blocked until this is called.
        public void recover_empty () throws GLib.Error {
            if (!recovery_target_is_missing (target)) {
                throw new GLib.IOError.FAILED ("Tags file exists; nothing to recover");
            }
            if (!CorruptionQuarantine.exists (target)) {
                throw new GLib.IOError.FAILED ("No quarantined tags to recover from");
            }
            write_snapshot (builtin_defaults_snapshot ());
        }

        private void write_snapshot (TagsSnapshot snapshot) throws GLib.Error {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (snapshot.to_json ());
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            writer.write_bytes (target, new GLib.Bytes (data.data[0:length]));
        }
    }
}
