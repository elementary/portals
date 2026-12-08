/*
 * SPDX-FileCopyrightText: 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

public class RemoteDesktop.Session : PortalSession {
    public Mutter.RemoteDesktopSession mutter_session { get; construct; }

    private DeviceType device_types;

    public Session (DBusConnection connection, string object_path, Mutter.RemoteDesktopSession mutter_session) {
        Object (connection: connection, object_path: object_path, mutter_session: mutter_session);
    }

    construct {
        mutter_session.closed.connect (on_mutter_session_closed);
    }

    private void on_mutter_session_closed () {
        close.begin ();
    }

    internal void select_devices (DeviceType device_types) {
        this.device_types = device_types;
    }

    internal async HashTable<string, Variant> start (string app_id, string parent_window, out uint response) throws Error {
        //  var dialog = new Dialog (source_types, allow_multiple) {
        //      title = _("An application wants to access the screen"),
        //      secondary_icon = new ThemedIcon ("emblem-portal-screencast"),
        //      secondary_text = _("Select which parts of the screen to share:"),
        //      parent_handle = parent_window
        //  };

        //  if (app_id != "") {
        //      var app_info = new DesktopAppInfo (app_id + ".desktop");
        //      if (app_info != null) {
        //          dialog.primary_icon = app_info.get_icon ();
        //          dialog.title = _("“%s” wants to access the screen").printf (app_info.get_display_name ());
        //      }
        //  }

        //  dialog.response.connect ((response) => {
        //      switch (response) {
        //          case ALLOW:
        //              setup_recording.begin (
        //                  dialog.get_selected_windows (),
        //                  dialog.get_selected_monitors (),
        //                  dialog.get_virtual ()
        //              );
        //              break;

        //          case CANCEL:
        //          case DELETE_EVENT:
        //              started (1, streams);
        //              break;
        //      }

        //      dialog.destroy ();
        //  });

        //  dialog.present ();
        yield mutter_session.start ();

        response = 0;

        var results = new HashTable<string, Variant> (str_hash, str_equal);
        results["devices"] = device_types;

        return results;
    }

    internal async void notify_pointer_motion_relative (double dx, double dy) throws Error {
        yield mutter_session.notify_pointer_motion_relative (dx, dy);
    }

    internal async void notify_pointer_motion_absolute (uint stream, double x, double y) throws Error {
        // uint to string? What is the mapping?
        yield mutter_session.notify_pointer_motion_absolute ("TODO", x, y);
    }

    internal async void notify_pointer_button (int button, bool state) throws Error {
        yield mutter_session.notify_pointer_button (button, state);
    }

    internal async void notify_pointer_axis (double dx, double dy, bool finished) throws Error {
        uint flags = finished ? 1 : 0;
        yield mutter_session.notify_pointer_axis (dx, dy, flags);
    }

    internal async void notify_pointer_axis_discrete (uint axis, int steps) throws Error {
        yield mutter_session.notify_pointer_axis_discrete (axis, steps);
    }

    internal async void notify_keyboard_keycode (uint keycode, bool state) throws Error {
        yield mutter_session.notify_keyboard_keycode (keycode, state);
    }

    internal async void notify_keyboard_keysym (uint keysym, bool state) throws Error {
        yield mutter_session.notify_keyboard_keysym (keysym, state);
    }

    public async override void close () throws DBusError, IOError {
        try {
            yield mutter_session.stop ();
        } catch (Error e) {
            warning ("Failed to stop mutter RemoteDesktop session: %s", e.message);
        }

        yield base.close ();
    }
}
