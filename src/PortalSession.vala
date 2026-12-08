/*
 * SPDX-FileCopyrightText: 2024 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

[DBus (name = "org.freedesktop.impl.portal.Session")]
public abstract class PortalSession : Object {
    public signal void closed ();

    [DBus (name = "version")]
    public uint version { get; default = 1; }

    [DBus (visible = "false")]
    public DBusConnection connection { get; construct; }
    [DBus (visible = "false")]
    public string object_path { get; construct; }

    private static HashTable<string, PortalSession> sessions;

    private uint register_id = 0;

    static construct {
        sessions = new HashTable<string, PortalSession> (str_hash, str_equal);
    }

    /**
     * This will only work after {@link export} has been called.
     */
    public static PortalSession? lookup (string object_path) {
        return sessions[object_path];
    }

    internal void export () throws Error {
        register_id = connection.register_object (object_path, this);

        sessions[object_path] = this;
    }

    public async virtual void close () throws DBusError, IOError {
        closed ();

        if (register_id != 0) {
            connection.unregister_object (register_id);
        }

        sessions.remove (object_path);
    }
}
