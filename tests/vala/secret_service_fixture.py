#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

"""Private-bus mock ``org.freedesktop.secrets`` for the auth/sync smoke.

Owns the Secret Service name ONLY on the private ``dbus-daemon`` address
passed via ``--address``; it never touches the real session bus or the host
keyring. Items live in memory only. Every access is audit-logged to
``--audit`` as one JSON object per line, and only the selected application profile's production attributes are accepted:

    service=net.armatik.Kitsune, username=session,
    application=Python keyring library

Any other service is rejected
with ``org.freedesktop.DBus.Error.AccessDenied`` and still audit-logged, so a
test can assert that zero non-production accesses happened.

The implemented surface is the libsecret/secretstorage-used subset of the
Secret Service spec: Service.OpenSession(plain)/SearchItems/GetSecrets/
ReadAlias/SetAlias/Unlock/Lock, Collection.SearchItems/CreateItem/Delete,
Item.GetSecret/SetSecret/Delete, Session.Close and
org.freedesktop.DBus.Properties.Get/GetAll/Set (via the GDBus property
closures). ``GetSecret``/``GetSecrets`` return the plain-session secret
encoding ``(session, parameters, value, content_type)``. DH sessions are
answered with ``NotSupported`` so clients fall back to plain.

Signals ``READY`` on stdout once the name is owned and the objects are
registered. Missing PyGObject D-Bus support is a hard error (non-zero exit),
never a fallback to a real Secret Service.
"""

import argparse
import json
import os
import signal
import sys
import time

try:
    import gi

    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib
except (ImportError, ValueError) as error:  # pragma: no cover - hard failure
    print(f"FATAL: PyGObject D-Bus support unavailable: {error}", file=sys.stderr)
    raise SystemExit(1)

APPLICATION_ID = os.environ.get("KITSUNE_TEST_APPLICATION_ID", "net.armatik.Kitsune")
USERNAME = "session"
APPLICATION = "Python keyring library"

SERVICE_PATH = "/org/freedesktop/secrets"
COLLECTION_PATH = "/org/freedesktop/secrets/aliases/default"
SESSION_PREFIX = "/org/freedesktop/secrets/session/s"
ITEM_PREFIX = COLLECTION_PATH + "/i"

SERVICE_IFACE = "org.freedesktop.Secret.Service"
COLLECTION_IFACE = "org.freedesktop.Secret.Collection"
ITEM_IFACE = "org.freedesktop.Secret.Item"
SESSION_IFACE = "org.freedesktop.Secret.Session"
PROPERTIES_IFACE = "org.freedesktop.DBus.Properties"

ACCESS_DENIED = "org.freedesktop.DBus.Error.AccessDenied"
NOT_SUPPORTED = "org.freedesktop.DBus.Error.NotSupported"
UNKNOWN_METHOD = "org.freedesktop.DBus.Error.UnknownMethod"

INTROSPECTION_XML = """
<node>
  <interface name="org.freedesktop.Secret.Service">
    <method name="OpenSession">
      <arg name="algorithm" type="s" direction="in"/>
      <arg name="input" type="v" direction="in"/>
      <arg name="output" type="v" direction="out"/>
      <arg name="result" type="o" direction="out"/>
    </method>
    <method name="CreateCollection">
      <arg name="properties" type="a{sv}" direction="in"/>
      <arg name="alias" type="s" direction="in"/>
      <arg name="collection" type="o" direction="out"/>
      <arg name="prompt" type="o" direction="out"/>
    </method>
    <method name="SearchItems">
      <arg name="attributes" type="a{ss}" direction="in"/>
      <arg name="unlocked" type="ao" direction="out"/>
      <arg name="locked" type="ao" direction="out"/>
    </method>
    <method name="Unlock">
      <arg name="objects" type="ao" direction="in"/>
      <arg name="unlocked" type="ao" direction="out"/>
      <arg name="prompt" type="o" direction="out"/>
    </method>
    <method name="Lock">
      <arg name="objects" type="ao" direction="in"/>
      <arg name="locked" type="ao" direction="out"/>
      <arg name="prompt" type="o" direction="out"/>
    </method>
    <method name="GetSecrets">
      <arg name="items" type="ao" direction="in"/>
      <arg name="session" type="o" direction="in"/>
      <arg name="secrets" type="a{o(oayays)}" direction="out"/>
    </method>
    <method name="ReadAlias">
      <arg name="name" type="s" direction="in"/>
      <arg name="collection" type="o" direction="out"/>
    </method>
    <method name="SetAlias">
      <arg name="name" type="s" direction="in"/>
      <arg name="collection" type="o" direction="in"/>
    </method>
    <property name="Collections" type="ao" access="read"/>
  </interface>
  <interface name="org.freedesktop.Secret.Collection">
    <method name="Delete">
      <arg name="prompt" type="o" direction="out"/>
    </method>
    <method name="SearchItems">
      <arg name="attributes" type="a{ss}" direction="in"/>
      <arg name="results" type="ao" direction="out"/>
    </method>
    <method name="CreateItem">
      <arg name="properties" type="a{sv}" direction="in"/>
      <arg name="secret" type="(oayays)" direction="in"/>
      <arg name="replace" type="b" direction="in"/>
      <arg name="item" type="o" direction="out"/>
      <arg name="prompt" type="o" direction="out"/>
    </method>
    <property name="Items" type="ao" access="read"/>
    <property name="Label" type="s" access="readwrite"/>
    <property name="Locked" type="b" access="read"/>
    <property name="Created" type="t" access="read"/>
    <property name="Modified" type="t" access="read"/>
  </interface>
  <interface name="org.freedesktop.Secret.Item">
    <method name="Delete">
      <arg name="prompt" type="o" direction="out"/>
    </method>
    <method name="GetSecret">
      <arg name="session" type="o" direction="in"/>
      <arg name="secret" type="(oayays)" direction="out"/>
    </method>
    <method name="SetSecret">
      <arg name="secret" type="(oayays)" direction="in"/>
    </method>
    <property name="Locked" type="b" access="read"/>
    <property name="Attributes" type="a{ss}" access="readwrite"/>
    <property name="Label" type="s" access="readwrite"/>
    <property name="Created" type="t" access="read"/>
    <property name="Modified" type="t" access="read"/>
  </interface>
  <interface name="org.freedesktop.Secret.Session">
    <method name="Close"/>
  </interface>
</node>
"""


def variant_value(value):
    """Unwrap a possibly-nested GVariant produced by unpacking ``a{sv}``."""
    while isinstance(value, GLib.Variant):
        value = value.unpack()
    return value


class SecretServiceMock:
    def __init__(self, audit_path):
        self.audit_path = audit_path
        self.items = {}
        self.sessions = {}
        self.aliases = {"default": COLLECTION_PATH}
        self.item_counter = 0
        self.session_counter = 0
        self.created = int(time.time())
        self.node = Gio.DBusNodeInfo.new_for_xml(INTROSPECTION_XML)
        self.interfaces = {iface.name: iface for iface in self.node.interfaces}
        self.connection = None
        self.registered = []
        self.loop = GLib.MainLoop()
        self.name_lost = False

    # --- audit -----------------------------------------------------------

    def audit(self, method, attributes):
        attributes = attributes or {}
        entry = {
            "method": method,
            "service": attributes.get("service"),
            "username": attributes.get("username"),
            "application": attributes.get("application"),
            "attributes": attributes,
        }
        with open(self.audit_path, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(entry, sort_keys=True) + "\n")
            handle.flush()
        return entry

    def allowed(self, attributes):
        if attributes.get("service") != APPLICATION_ID:
            return False
        if attributes.get("username") != USERNAME:
            return False
        if "application" in attributes and attributes["application"] != APPLICATION:
            return False
        return True

    def reject(self, invocation, method, attributes):
        self.audit(method, attributes)
        invocation.return_dbus_error(
            ACCESS_DENIED,
            f"mock secret service accepts only {APPLICATION_ID}/{USERNAME}",
        )

    # --- item helpers ----------------------------------------------------

    def item_attributes(self, item_path):
        item = self.items.get(item_path)
        return item["attributes"] if item else {}

    def matching_items(self, attributes):
        # xdg:schema is libsecret schema metadata, not credential identity:
        # secretstorage (the helper) omits it while libsecret (the app) adds
        # it, so matching on it would split one logical token into two items.
        query = {key: value for key, value in attributes.items() if key != "xdg:schema"}
        return [
            path
            for path, item in self.items.items()
            if all(item["attributes"].get(key) == value for key, value in query.items())
        ]

    def secret_struct(self, item, session_path):
        return (session_path, b"", item["value"], "text/plain")

    def new_item_path(self):
        self.item_counter += 1
        return f"{ITEM_PREFIX}{self.item_counter}"

    # --- registration ----------------------------------------------------

    def register(self, path, interface_name):
        iface = self.interfaces[interface_name]
        registration = self.connection.register_object(
            path,
            iface,
            self.on_method_call,
            self.on_get_property,
            self.on_set_property,
        )
        self.registered.append(registration)

    def register_core(self):
        self.register(SERVICE_PATH, SERVICE_IFACE)
        self.register(COLLECTION_PATH, COLLECTION_IFACE)

    def register_session(self, session_path):
        self.register(session_path, SESSION_IFACE)

    def register_item(self, item_path):
        self.register(item_path, ITEM_IFACE)

    # --- method dispatch -------------------------------------------------

    def on_method_call(self, connection, sender, object_path, interface_name,
                       method_name, parameters, invocation):
        args = parameters.unpack()
        handler = None
        # Dispatch by interface to keep Service/Collection SearchItems apart.
        if interface_name == SERVICE_IFACE:
            handler = getattr(self, "service_" + method_name, None)
        elif interface_name == COLLECTION_IFACE:
            handler = getattr(self, "collection_" + method_name, None)
        elif interface_name == ITEM_IFACE:
            handler = getattr(self, "item_" + method_name, None)
        elif interface_name == SESSION_IFACE:
            handler = getattr(self, "session_" + method_name, None)
        if handler is None:
            invocation.return_dbus_error(
                UNKNOWN_METHOD, f"Unknown method {interface_name}.{method_name}")
            return
        handler(args, invocation, object_path)

    # --- Service ---------------------------------------------------------

    def service_OpenSession(self, args, invocation, object_path):
        algorithm, _input = args
        self.audit("Service.OpenSession", {})
        if algorithm != "plain":
            invocation.return_dbus_error(NOT_SUPPORTED, "only the plain session is supported")
            return
        self.session_counter += 1
        session_path = f"{SESSION_PREFIX}{self.session_counter}"
        self.sessions[session_path] = True
        self.register_session(session_path)
        output = GLib.Variant("v", GLib.Variant("s", ""))
        invocation.return_value(GLib.Variant("(vo)", (output, session_path)))

    def service_CreateCollection(self, args, invocation, object_path):
        invocation.return_dbus_error(NOT_SUPPORTED, "the default collection already exists")

    def service_SearchItems(self, args, invocation, object_path):
        attributes = args[0]
        if not self.allowed(attributes):
            self.reject(invocation, "Service.SearchItems", attributes)
            return
        self.audit("Service.SearchItems", attributes)
        matches = self.matching_items(attributes)
        invocation.return_value(GLib.Variant("(aoao)", (matches, [])))

    def service_GetSecrets(self, args, invocation, object_path):
        item_paths, session_path = args
        secrets = {}
        for item_path in item_paths:
            attributes = self.item_attributes(item_path)
            if not self.allowed(attributes):
                self.reject(invocation, "Service.GetSecrets", attributes)
                return
            self.audit("Service.GetSecrets", attributes)
            item = self.items.get(item_path)
            if item is not None:
                secrets[item_path] = self.secret_struct(item, session_path)
        invocation.return_value(GLib.Variant("(a{o(oayays)})", (secrets,)))

    def service_ReadAlias(self, args, invocation, object_path):
        name = args[0]
        self.audit("Service.ReadAlias", {})
        invocation.return_value(GLib.Variant("(o)", (self.aliases.get(name, "/"),)))

    def service_SetAlias(self, args, invocation, object_path):
        name, collection = args
        self.audit("Service.SetAlias", {})
        self.aliases[name] = collection
        invocation.return_value(None)

    def service_Unlock(self, args, invocation, object_path):
        objects = args[0]
        self.audit("Service.Unlock", {})
        invocation.return_value(GLib.Variant("(aoo)", (objects, "/")))

    def service_Lock(self, args, invocation, object_path):
        objects = args[0]
        self.audit("Service.Lock", {})
        invocation.return_value(GLib.Variant("(aoo)", (objects, "/")))

    # --- Collection ------------------------------------------------------

    def collection_SearchItems(self, args, invocation, object_path):
        attributes = args[0]
        if not self.allowed(attributes):
            self.reject(invocation, "Collection.SearchItems", attributes)
            return
        self.audit("Collection.SearchItems", attributes)
        invocation.return_value(GLib.Variant("(ao)", (self.matching_items(attributes),)))

    def collection_CreateItem(self, args, invocation, object_path):
        properties, secret, replace = args
        label = variant_value(properties.get(ITEM_IFACE + ".Label", ""))
        attributes = variant_value(properties.get(ITEM_IFACE + ".Attributes", {}))
        if not self.allowed(attributes):
            self.reject(invocation, "Collection.CreateItem", attributes)
            return
        self.audit("Collection.CreateItem", attributes)
        value = bytes(secret[2])
        existing = self.matching_items(attributes) if replace else []
        if existing:
            item_path = existing[0]
            item = self.items[item_path]
            item["value"] = value
            item["label"] = label
            item["modified"] = int(time.time())
        else:
            item_path = self.new_item_path()
            now = int(time.time())
            self.items[item_path] = {
                "attributes": dict(attributes),
                "label": label,
                "value": value,
                "created": now,
                "modified": now,
            }
            self.register_item(item_path)
        invocation.return_value(GLib.Variant("(oo)", (item_path, "/")))

    def collection_Delete(self, args, invocation, object_path):
        self.audit("Collection.Delete", {})
        self.items.clear()
        invocation.return_value(GLib.Variant("(o)", ("/",)))

    # --- Item ------------------------------------------------------------

    def item_GetSecret(self, args, invocation, object_path):
        session_path = args[0]
        attributes = self.item_attributes(object_path)
        if not self.allowed(attributes):
            self.reject(invocation, "Item.GetSecret", attributes)
            return
        self.audit("Item.GetSecret", attributes)
        item = self.items[object_path]
        invocation.return_value(GLib.Variant("((oayays))", (self.secret_struct(item, session_path),)))

    def item_SetSecret(self, args, invocation, object_path):
        secret = args[0]
        attributes = self.item_attributes(object_path)
        if not self.allowed(attributes):
            self.reject(invocation, "Item.SetSecret", attributes)
            return
        self.audit("Item.SetSecret", attributes)
        self.items[object_path]["value"] = bytes(secret[2])
        self.items[object_path]["modified"] = int(time.time())
        invocation.return_value(None)

    def item_Delete(self, args, invocation, object_path):
        attributes = self.item_attributes(object_path)
        if not self.allowed(attributes):
            self.reject(invocation, "Item.Delete", attributes)
            return
        self.audit("Item.Delete", attributes)
        self.items.pop(object_path, None)
        invocation.return_value(GLib.Variant("(o)", ("/",)))

    # --- Session ---------------------------------------------------------

    def session_Close(self, args, invocation, object_path):
        self.sessions.pop(object_path, None)
        invocation.return_value(None)

    # --- properties ------------------------------------------------------

    def on_get_property(self, connection, sender, object_path, interface_name,
                        property_name):
        if interface_name == SERVICE_IFACE and property_name == "Collections":
            return GLib.Variant("ao", [COLLECTION_PATH])
        if interface_name == COLLECTION_IFACE:
            if property_name == "Items":
                return GLib.Variant("ao", list(self.items.keys()))
            if property_name == "Label":
                return GLib.Variant("s", "Default")
            if property_name == "Locked":
                return GLib.Variant("b", False)
            if property_name in ("Created", "Modified"):
                return GLib.Variant("t", self.created)
        if interface_name == ITEM_IFACE:
            item = self.items.get(object_path)
            if item is None:
                return None
            if property_name == "Attributes":
                return GLib.Variant("a{ss}", item["attributes"])
            if property_name == "Label":
                return GLib.Variant("s", item["label"])
            if property_name == "Locked":
                return GLib.Variant("b", False)
            if property_name == "Created":
                return GLib.Variant("t", item["created"])
            if property_name == "Modified":
                return GLib.Variant("t", item["modified"])
        return None

    def on_set_property(self, connection, sender, object_path, interface_name,
                        property_name, value):
        if interface_name == ITEM_IFACE and object_path in self.items:
            item = self.items[object_path]
            if property_name == "Label":
                item["label"] = variant_value(value)
                return True
            if property_name == "Attributes":
                attributes = variant_value(value)
                if not self.allowed(attributes):
                    return False
                item["attributes"] = dict(attributes)
                return True
        if interface_name == COLLECTION_IFACE and property_name == "Label":
            return True
        return False

    # --- lifecycle -------------------------------------------------------

    def on_bus_acquired(self, connection, name):
        self.connection = connection
        self.register_core()

    def on_name_acquired(self, connection, name):
        print("READY", flush=True)

    def on_name_lost(self, connection, name):
        print(f"FATAL: lost or could not own {name}", file=sys.stderr, flush=True)
        self.name_lost = True
        self.loop.quit()

    def run(self, address):
        # Own the name on a proper message-bus connection. The private address
        # is authoritative: point the session bus at it so Gio.bus_own_name
        # (which performs the bus Hello handshake) never reaches the real bus.
        os.environ["DBUS_SESSION_BUS_ADDRESS"] = address
        self.owner_id = Gio.bus_own_name(
            Gio.BusType.SESSION,
            "org.freedesktop.secrets",
            Gio.BusNameOwnerFlags.NONE,
            self.on_bus_acquired,
            self.on_name_acquired,
            self.on_name_lost,
        )
        for signum in (signal.SIGTERM, signal.SIGINT):
            GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signum, self.on_signal)
        self.loop.run()
        Gio.bus_unown_name(self.owner_id)
        return 1 if self.name_lost else 0

    def on_signal(self, *_args):
        self.loop.quit()
        return GLib.SOURCE_REMOVE


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--address", required=True, help="private dbus-daemon address")
    parser.add_argument("--audit", required=True, help="audit log file (JSON lines)")
    args = parser.parse_args()
    mock = SecretServiceMock(args.audit)
    return mock.run(args.address)


if __name__ == "__main__":
    raise SystemExit(main())
