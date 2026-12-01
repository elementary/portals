/*
 * SPDX-FileCopyrightText: 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

[Flags]
public enum RemoteDesktop.DeviceType {
    KEYBOARD = 1,
    POINTER = 2,
    TOUCHSCREEN = 4,
}

[DBus (name = "org.gnome.Mutter.RemoteDesktop")]
public interface Mutter.RemoteDesktopInterface : Object {
    public abstract int version { get; }
    public abstract RemoteDesktop.DeviceType supported_device_types { get; }

    public abstract async ObjectPath create_session () throws DBusError, IOError;
}

[DBus (name = "org.gnome.Mutter.RemoteDesktop.Session")]
public interface Mutter.RemoteDesktopSession : Object {
    public signal void closed ();

    public abstract async void start () throws DBusError, IOError;
    public abstract async void stop () throws DBusError, IOError;

    public abstract async void notify_pointer_motion_relative (double dx, double dy) throws DBusError, IOError;
    public abstract async void notify_pointer_motion_absolute (string stream, double x, double y) throws DBusError, IOError;
    public abstract async void notify_pointer_button (int button, bool state) throws DBusError, IOError;
    public abstract async void notify_pointer_axis (double dx, double dy, uint flags) throws DBusError, IOError;
    public abstract async void notify_pointer_axis_discrete (uint axis, int steps) throws DBusError, IOError;
    public abstract async void notify_keyboard_keycode (uint keycode, bool state) throws DBusError, IOError;
    public abstract async void notify_keyboard_keysym (uint keysim, bool state) throws DBusError, IOError;
}

[DBus (name = "org.freedesktop.impl.portal.RemoteDesktop")]
public class RemoteDesktop.Portal : Object {
    [DBus (name = "version")]
    public uint version { get; default = 1; }

    public DeviceType available_device_types {
        get {
            if (mutter_proxy == null) {
                return 0;
            }

            return mutter_proxy.supported_device_types;
        }
    }

    private DBusConnection connection;

    private Mutter.RemoteDesktopInterface? mutter_proxy;

    public Portal (DBusConnection connection) {
        this.connection = connection;

        init.begin ();
    }

    private async void init () {
        try {
            mutter_proxy = yield Bus.get_proxy (SESSION, "org.gnome.Mutter.RemoteDesktop", "/org/gnome/Mutter/RemoteDesktop");
        } catch (Error e) {
            critical ("Failed to acquire mutter remote desktop proxy, RemoteDesktop portal not available: %s", e.message);
        }
    }

    public async void create_session (
        ObjectPath handle,
        ObjectPath session_handle,
        string app_id,
        HashTable<string, Variant> options,
        out uint response,
        out HashTable<string, Variant> results
    ) throws DBusError, IOError {
        if (mutter_proxy == null) {
            throw new IOError.NOT_CONNECTED ("Mutter proxy not available");
        }

        Mutter.RemoteDesktopSession mutter_session;
        try {
            var object_path = yield mutter_proxy.create_session ();

            mutter_session = yield Bus.get_proxy (SESSION, "org.gnome.Mutter.RemoteDesktop", object_path);
        } catch (Error e) {
            throw new IOError.FAILED ("Failed to create mutter session: %s".printf (e.message));
        }

        var session = new Session (connection, session_handle, mutter_session);

        try {
            session.export ();
        } catch (Error e) {
            warning ("Failed to export session object: %s", e.message);
            throw new DBusError.OBJECT_PATH_IN_USE (e.message);
        }

        response = 0;
        results = new HashTable<string, Variant> (str_hash, str_equal);
    }

    private static Session lookup_session (ObjectPath handle) throws IOError {
        var session = PortalSession.lookup (handle);

        if (session is Session) {
            return (Session) session;
        }

        throw new IOError.NOT_FOUND ("Didnt find a session with handle %s".printf (handle));
    }

    public async void select_devices (
        ObjectPath handle,
        ObjectPath session_handle,
        string app_id,
        HashTable<string, Variant> options,
        out uint response,
        out HashTable<string, Variant> results
    ) throws DBusError, IOError {
        var device_types = available_device_types;
        if ("types" in options) {
            device_types = (DeviceType) options["types"];
        }

        lookup_session (session_handle).select_devices (device_types);

        response = 0;
        results = new HashTable<string, Variant> (str_hash, str_equal);
    }

    public async void start (
        ObjectPath handle,
        ObjectPath session_handle,
        string app_id,
        string parent_window,
        HashTable<string, Variant> options,
        out uint response,
        out HashTable<string, Variant> results
    ) throws DBusError, IOError {
        try {
            results = yield lookup_session (session_handle).start (app_id, parent_window, out response);
        } catch (Error e) {
            response = 2;
            warning ("Failed to start remote desktop session: %s", e.message);
            results = new HashTable<string, Variant> (str_hash, str_equal);
        }
    }

    public async void notify_pointer_motion (
        ObjectPath session_handle,
        HashTable<string, Variant> options,
        double dx,
        double dy
    ) throws DBusError, IOError {
        try {
            yield lookup_session (session_handle).notify_pointer_motion_relative (dx, dy);
        } catch (Error e) {
            warning ("Failed to notify pointer motion relative: %s", e.message);
            throw new IOError.FAILED ("Failed to notify pointer motion relative: %s".printf (e.message));
        }
    }

    public async void notify_pointer_motion_absolute (
        ObjectPath session_handle,
        HashTable<string, Variant> options,
        uint stream,
        double x,
        double y
    ) throws DBusError, IOError {
        try {
            yield lookup_session (session_handle).notify_pointer_motion_absolute (stream, x, y);
        } catch (Error e) {
            warning ("Failed to notify pointer motion absolute: %s", e.message);
            throw new IOError.FAILED ("Failed to notify pointer motion absolute: %s".printf (e.message));
        }
    }

    public async void notify_pointer_button (
        ObjectPath session_handle,
        HashTable<string, Variant> options,
        int button,
        uint state
    ) throws DBusError, IOError {
        try {
            yield lookup_session (session_handle).notify_pointer_button (button, state == 1);
        } catch (Error e) {
            warning ("Failed to notify pointer motion absolute: %s", e.message);
            throw new IOError.FAILED ("Failed to notify pointer motion absolute: %s".printf (e.message));
        }
    }

    public async void notify_pointer_axis (
        ObjectPath session_handle,
        HashTable<string, Variant> options,
        double dx,
        double dy
    ) throws DBusError, IOError {
        var finished = false;
        if ("finished" in options) {
            finished = (bool) options["finished"];
        }

        try {
            yield lookup_session (session_handle).notify_pointer_axis (dx, dy, finished);
        } catch (Error e) {
            warning ("Failed to notify pointer motion relative: %s", e.message);
            throw new IOError.FAILED ("Failed to notify pointer motion relative: %s".printf (e.message));
        }
    }

    public async void notify_pointer_axis_discrete (
        ObjectPath session_handle,
        HashTable<string, Variant> options,
        uint axis,
        int steps
    ) throws DBusError, IOError {
        try {
            yield lookup_session (session_handle).notify_pointer_axis_discrete (axis, steps);
        } catch (Error e) {
            warning ("Failed to notify pointer motion relative: %s", e.message);
            throw new IOError.FAILED ("Failed to notify pointer motion relative: %s".printf (e.message));
        }
    }

    public async void notify_keyboard_keycode (
        ObjectPath session_handle,
        HashTable<string, Variant> options,
        int keycode,
        uint state
    ) throws DBusError, IOError {
        try {
            yield lookup_session (session_handle).notify_keyboard_keycode ((uint) keycode, state == 1);
        } catch (Error e) {
            warning ("Failed to notify keyboard keycode: %s", e.message);
            throw new IOError.FAILED ("Failed to notify keyboard keycode: %s".printf (e.message));
        }
    }

    public async void notify_keyboard_keysym (
        ObjectPath session_handle,
        HashTable<string, Variant> options,
        int keysym,
        uint state
    ) throws DBusError, IOError {
        try {
            yield lookup_session (session_handle).notify_keyboard_keysym ((uint) keysym, state == 1);
        } catch (Error e) {
            warning ("Failed to notify keyboard keysym: %s", e.message);
            throw new IOError.FAILED ("Failed to notify keyboard keysym: %s".printf (e.message));
        }
    }
}
