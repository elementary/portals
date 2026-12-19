/*
 * SPDX-FileCopyrightText: 2024 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

[DBus (name = "org.gnome.Mutter.ScreenCast")]
private interface Mutter.ScreenCast : Object {
    public abstract async ObjectPath create_session (HashTable<string, Variant> options) throws DBusError, IOError;
}

[DBus (name = "org.gnome.Mutter.ScreenCast.Session")]
private interface Mutter.ScreenCastSession : Object {
    public signal void closed ();

    public abstract async ObjectPath record_area (int x, int y, int width, int height, HashTable<string, Variant> properties) throws DBusError, IOError;
    public abstract async ObjectPath record_monitor (string connector, HashTable<string, Variant> properties) throws DBusError, IOError;
    public abstract async ObjectPath record_virtual (HashTable<string, Variant> properties) throws DBusError, IOError;
    public abstract async ObjectPath record_window (HashTable<string, Variant> properties) throws DBusError, IOError;

    public abstract async void start () throws DBusError, IOError;
    public abstract async void stop () throws DBusError, IOError;
}

[DBus (name = "org.gnome.Mutter.ScreenCast.Stream")]
private interface Mutter.ScreenCastStream : Object {
    public abstract HashTable<string, Variant> parameters { owned get; }

    public signal void pipe_wire_stream_added (uint node_id);
}

public class ScreenCast.ScreenCastManager : Object {
    public struct PipeWireStream {
        uint node_id;
        HashTable<string, Variant> properties;
    }

    public signal void started (uint response, PipeWireStream[] streams);

    private Mutter.ScreenCastSession session;

    private PipeWireStream[] streams = {};
    private int required_streams = 0;

    public async ScreenCastManager (HashTable<string, Variant> options) throws Error {
        var proxy = yield Bus.get_proxy<Mutter.ScreenCast> (SESSION, "org.gnome.Mutter.ScreenCast", "/org/gnome/Mutter/ScreenCast");
        var session_handle = yield proxy.create_session (options);

        session = yield Bus.get_proxy (SESSION, "org.gnome.Mutter.ScreenCast", session_handle);
    }

    private uint get_mutter_cursor_mode (CursorMode cursor_mode) {
        switch (cursor_mode) {
            case HIDDEN:
                return 0;
            case EMBEDDED:
                return 1;
            case METADATA:
                return 2;
        }

        return 0;
    }

    public async void record_selection (uint64[] selected_windows, string[] selected_monitors, bool is_virtual, CursorMode cursor_mode) {
        //Should we fail if one fails or if all fail? Currently it's all
        foreach (var window in selected_windows) {
            if (yield record_window (window, cursor_mode)) {
                required_streams++;
            }
        }

        foreach (var connector in selected_monitors) {
            if (yield record_monitor (connector, cursor_mode)) {
                required_streams++;
            }
        }

        if (is_virtual && yield record_virtual (cursor_mode)) {
            required_streams++;
        }

        if (required_streams == 0) {
            warning ("At least one stream has to be successfully setup.");
            started (2, streams);
            return;
        }

        try {
            yield session.start ();
        } catch (Error e) {
            warning ("Failed to start mutter session: %s", e.message);
            started (2, streams);
        }
    }

    private async bool record_window (uint64 uid, CursorMode cursor_mode) {
        var options = new HashTable<string, Variant> (str_hash, str_equal);
        options["window-id"] = uid;
        options["cursor-mode"] = get_mutter_cursor_mode (cursor_mode);

        ObjectPath path;
        try {
            path = yield session.record_window (options);
        } catch (Error e) {
            warning ("Failed to record window: %s", e.message);
            return false;
        }

        return yield setup_mutter_stream (path, WINDOW);
    }

    private async bool record_monitor (string connector, CursorMode cursor_mode) {
        var options = new HashTable<string, Variant> (str_hash, str_equal);
        options["cursor-mode"] = get_mutter_cursor_mode (cursor_mode);

        ObjectPath path;
        try {
            path = yield session.record_monitor (connector, options);
        } catch (Error e) {
            warning ("Failed to record virtual: %s", e.message);
            return false;
        }

        return yield setup_mutter_stream (path, MONITOR);
    }

    private async bool record_virtual (CursorMode cursor_mode) {
        var options = new HashTable<string, Variant> (str_hash, str_equal);
        options["cursor-mode"] = get_mutter_cursor_mode (cursor_mode);

        ObjectPath path;
        try {
            path = yield session.record_virtual (options);
        } catch (Error e) {
            warning ("Failed to record virtual: %s", e.message);
            return false;
        }

        return yield setup_mutter_stream (path, VIRTUAL);
    }

    private async bool setup_mutter_stream (ObjectPath proxy_path, SourceType source_type) {
        Mutter.ScreenCastStream mutter_stream;
        try {
            mutter_stream = yield Bus.get_proxy (SESSION, "org.gnome.Mutter.ScreenCast", proxy_path);
        } catch (Error e) {
            warning ("Failed to get mutter stream proxy: %s", e.message);
            return false;
        }

        mutter_stream.pipe_wire_stream_added.connect ((node_id) => {
            var properties = new HashTable<string, Variant> (str_hash, str_equal);
            properties["source_type"] = source_type;

            if ("size" in mutter_stream.parameters) {
                properties["size"] = mutter_stream.parameters["size"];
            }

            if ("position" in mutter_stream.parameters) {
                properties["position"] = mutter_stream.parameters["position"];
            }

            PipeWireStream stream = {
                node_id,
                properties
            };

            pipe_wire_stream_added (stream);
        });

        return true;
    }

    private void pipe_wire_stream_added (PipeWireStream pipe_wire_stream) {
        streams += pipe_wire_stream;
        if (streams.length == required_streams) {
            started (0, streams);
        }
    }

    public async void stop () {
        try {
            yield session.stop ();
        } catch (Error e) {
            warning ("Failed to stop mutter screencast session: %s", e.message);
        }
    }
}
