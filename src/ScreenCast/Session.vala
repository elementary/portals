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

[DBus (name = "org.freedesktop.impl.portal.Session")]
public class ScreenCast.Session : Object {
    public struct PipeWireStream {
        uint node_id;
        HashTable<string, Variant> properties;
    }

    public signal void closed (HashTable<string, Variant> details);

    internal signal void started (uint response, PipeWireStream[] streams, RestoreSessionData? restore_session_data = null);

    public uint version { get; default = 1; }

    private Mutter.ScreenCastSession session;

    private SourceType source_types;
    private bool allow_multiple;
    private CursorMode cursor_mode;
    private PersistMode persist_mode;
    private RestoreSession? restore_session;
    private bool should_reset_restore_session;

    private PipeWireStream[] streams = {};
    private RestoreSessionData? restore_session_data = null;
    private int required_streams = 0;

    internal async bool init () {
        Mutter.ScreenCast proxy;
        try {
            proxy = yield Bus.get_proxy (SESSION, "org.gnome.Mutter.ScreenCast", "/org/gnome/Mutter/ScreenCast");
        } catch (Error e) {
            warning ("Failed to get proxy: %s", e.message);
            return false;
        }

        string session_handle;
        try {
            session_handle = yield proxy.create_session (new HashTable<string, Variant> (str_hash, str_equal));
        } catch (Error e) {
            warning ("Failed to create session: %s", e.message);
            return false;
        }

        try {
            session = yield Bus.get_proxy (SESSION, "org.gnome.Mutter.ScreenCast", session_handle);
        } catch (Error e) {
            warning ("Failed to get session object: %s", e.message);
            return false;
        }

        return true;
    }

    internal void select_sources (
        SourceType source_types, bool allow_multiple, CursorMode cursor_mode,
        PersistMode persist_mode, RestoreSession? restore_session
    ) {
        this.source_types = source_types;
        this.allow_multiple = allow_multiple;
        this.cursor_mode = cursor_mode;
        this.persist_mode = persist_mode;
        this.restore_session = restore_session;

        if (restore_session != null && persist_mode == PersistMode.EXPLICITY_REVOKED) {
            should_reset_sources.begin (restore_session);
        }
    }

    internal void start (string app_id, string parent_window) {
        if (
            persist_mode == PersistMode.EXPLICITY_REVOKED &&
            !should_reset_restore_session && restore_session != null
        ) {
            RestoreSessionData restore_session = (RestoreSessionData) restore_session.data;
            setup_recording.begin (
                restore_session.selected_windows,
                restore_session.selected_monitors,
                restore_session.is_virtual,
                true
            );
            return;
        }

        var dialog = new Dialog (source_types, allow_multiple) {
            title = _("An application wants to access the screen"),
            secondary_icon = new ThemedIcon ("emblem-portal-screencast"),
            secondary_text = _("Select which parts of the screen to share:"),
            parent_handle = parent_window
        };

        if (app_id != "") {
            var app_info = new DesktopAppInfo (app_id + ".desktop");
            if (app_info != null) {
                dialog.primary_icon = app_info.get_icon ();
                dialog.title = _("“%s” wants to access the screen").printf (app_info.get_display_name ());
            }
        }

        dialog.response.connect ((response) => {
            switch (response) {
                case ALLOW:
                    setup_recording.begin (
                        dialog.get_selected_windows (),
                        dialog.get_selected_monitors (),
                        dialog.get_virtual (),
                        dialog.always_allow_screen_cast
                    );
                    break;
                case CANCEL:
                case DELETE_EVENT:
                    started (1, streams);
                    break;
            }

            dialog.destroy ();
        });

        dialog.present ();
    }

    private uint get_mutter_cursor_mode () {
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

    private async void setup_recording (
        uint64[] selected_windows, string[] selected_monitors, bool is_virtual, bool should_remind
    ) {
        //Should we fail if one fails or if all fail? Currently it's all
        uint64[] reminded_windows = {};
        string[] reminded_monitors = {};

        foreach (var window in selected_windows) {
            if (yield record_window (window)) {
                required_streams++;
                reminded_windows += window;
            }
        }

        foreach (var connector in selected_monitors) {
            if (yield record_monitor (connector)) {
                required_streams++;
                reminded_monitors += connector;
            }
        }

        if (is_virtual && yield record_virtual ()) {
            required_streams++;
        }

        if (required_streams == 0) {
            warning ("At least one stream has to be successfully setup.");
            started (2, streams);
            return;
        }

        if (should_remind) {
            restore_session_data = { reminded_windows, reminded_monitors, is_virtual };
        }

        try {
            yield session.start ();
        } catch (Error e) {
            warning ("Failed to start mutter session: %s", e.message);
            started (2, streams);
        }
    }

    private async bool record_window (uint64 uid) {
        var options = new HashTable<string, Variant> (str_hash, str_equal);
        options["window-id"] = uid;
        options["cursor-mode"] = get_mutter_cursor_mode ();

        ObjectPath path;
        try {
            path = yield session.record_window (options);
        } catch (Error e) {
            warning ("Failed to record window: %s", e.message);
            return false;
        }

        return yield setup_mutter_stream (path, WINDOW);
    }

    private async bool record_monitor (string connector) {
        var options = new HashTable<string, Variant> (str_hash, str_equal);
        options["cursor-mode"] = get_mutter_cursor_mode ();

        ObjectPath path;
        try {
            path = yield session.record_monitor (connector, options);
        } catch (Error e) {
            warning ("Failed to record virtual: %s", e.message);
            return false;
        }

        return yield setup_mutter_stream (path, MONITOR);
    }

    private async bool record_virtual () {
        var options = new HashTable<string, Variant> (str_hash, str_equal);
        options["cursor-mode"] = get_mutter_cursor_mode ();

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
            started (0, streams, restore_session_data);
        }
    }

    public async void close () throws DBusError, IOError {
        try {
            yield session.stop ();
        } catch (Error e) {
            warning ("Failed to close mutter ScreenCast session: %s", e.message);
        }

        closed (new HashTable<string, Variant> (str_hash, str_equal));
    }

    private async void should_reset_sources (RestoreSession restore_session) {
        RestoreSessionData restore_data = (RestoreSessionData) restore_session.data;
        if (MONITOR in source_types) {
            should_reset_monitor_sources (restore_data);
        }

        if (WINDOW in source_types) {
            should_reset_window_sources.begin (restore_data);
        }
    }

    private async void should_reset_window_sources (RestoreSessionData restore_data) {
        var desktop_integration = yield Gala.DesktopIntegration.get_instance ();

        if (desktop_integration == null) {
            debug ("No gala desktop integration found. Resetting sources");
            should_reset_restore_session = true;
            return;
        }

        try {
            Gala.DesktopIntegration.Window[] windows = yield desktop_integration.get_windows ();

            foreach (var selected_window in restore_data.selected_windows) {
                var has_existing_window = false;
                foreach (var window in windows) {
                    if (window.uid == selected_window) {
                        has_existing_window = true;
                        break;
                    }
                }
                if (!has_existing_window) {
                    should_reset_restore_session = true;
                    return;
                }
            }
        } catch (Error e) {
            warning ("Failed to get windows from desktop integration: %s", e.message);
            should_reset_restore_session = true;
            return;
        }
    }

    private void should_reset_monitor_sources (RestoreSessionData restore_data) {
        var monitor_tracker = new MonitorTracker ();
        foreach (var selected_monitor in restore_data.selected_monitors) {
            if (!monitor_tracker.monitors.any_match ((monitor) => monitor.connector == selected_monitor)) {
                should_reset_restore_session = true;
                return;
            }
        }
    }
}
