/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 elementary, Inc. (https://elementary.io)
 */

public sealed class Ag.GcrPrompt : Gcr.Prompt, Object {
    public string caller_window { owned get; set construct; }
    public string cancel_label { owned get; set construct; }
    public bool choice_chosen { get; set; }
    public string choice_label { owned get; set construct; }
    public string continue_label { owned get; set construct; }
    public string description { owned get; set construct; }
    public string message { owned get; set construct; }
    public bool password_new { get; set; }
    public int password_strength { get; }
    public string title { owned get; set construct; }
    public string warning { owned get; set construct; }

    private GcrConfirmDialog? confirm_dialog;
    private ulong confirm_response_id = 0;
    private Gcr.PromptReply confirm_result = CANCEL;
    private GcrPasswordDialog? password_dialog;
    private ulong password_response_id = 0;
    private string? responded_password;
    private GLib.SourceFunc? active_cancel_callback;

    public async Gcr.PromptReply confirm_async (GLib.Cancellable? cancellable) throws GLib.Error {
        dismiss_active_prompt ();
        confirm_result = CANCEL;

        if (cancellable != null && cancellable.is_cancelled ()) {
            return CANCEL;
        }

        bool invocation_done = false;
        var dialog = new GcrConfirmDialog (this);
        confirm_dialog = dialog;
        active_cancel_callback = confirm_async.callback;

        confirm_response_id = dialog.response.connect ((response) => {
            if (invocation_done) {
                return;
            }

            switch (response) {
                case Gtk.ResponseType.CANCEL:
                case Gtk.ResponseType.CLOSE:
                case Gtk.ResponseType.DELETE_EVENT:
                    confirm_result = CANCEL;
                    break;
                default:
                    confirm_result = CONTINUE;
                    break;
            }

            invocation_done = true;
            if (confirm_response_id != 0 && SignalHandler.is_connected (dialog, confirm_response_id)) {
                SignalHandler.disconnect (dialog, confirm_response_id);
            }
            confirm_response_id = 0;

            if (active_cancel_callback != null) {
                var cb = (owned) active_cancel_callback;
                cb ();
            }
        });

        ulong cancel_id = 0;
        if (cancellable != null) {
            cancel_id = cancellable.cancelled.connect (() => {
                Idle.add (() => {
                    if (!invocation_done) {
                        invocation_done = true;
                        dismiss_active_prompt ();
                    }
                    return Source.REMOVE;
                });
            });
        }

        dialog.present ();

        yield;

        invocation_done = true;
        active_cancel_callback = null;

        if (cancel_id != 0) {
            cancellable.disconnect (cancel_id);
        }

        destroy_confirm_dialog ();

        return confirm_result;
    }

    public async unowned string password_async (GLib.Cancellable? cancellable) throws GLib.Error {
        dismiss_active_prompt ();
        responded_password = null;

        if (cancellable != null && cancellable.is_cancelled ()) {
            return responded_password;
        }

        bool invocation_done = false;
        var dialog = new GcrPasswordDialog (this);
        password_dialog = dialog;
        active_cancel_callback = password_async.callback;

        password_response_id = dialog.response.connect ((response) => {
            if (invocation_done) {
                return;
            }

            switch (response) {
                case Gtk.ResponseType.CANCEL:
                case Gtk.ResponseType.CLOSE:
                case Gtk.ResponseType.DELETE_EVENT:
                    responded_password = null;
                    break;
                default:
                    responded_password = dialog.password;
                    break;
            }

            invocation_done = true;
            if (password_response_id != 0 && SignalHandler.is_connected (dialog, password_response_id)) {
                SignalHandler.disconnect (dialog, password_response_id);
            }
            password_response_id = 0;

            if (active_cancel_callback != null) {
                var cb = (owned) active_cancel_callback;
                cb ();
            }
        });

        ulong cancel_id = 0;
        if (cancellable != null) {
            cancel_id = cancellable.cancelled.connect (() => {
                Idle.add (() => {
                    if (!invocation_done) {
                        invocation_done = true;
                        dismiss_active_prompt ();
                    }
                    return Source.REMOVE;
                });
            });
        }

        dialog.present ();

        yield;

        invocation_done = true;
        active_cancel_callback = null;

        if (cancel_id != 0) {
            cancellable.disconnect (cancel_id);
        }

        destroy_password_dialog ();

        return responded_password;
    }

    public override void prompt_close () {
        dismiss_active_prompt ();
    }

    private void dismiss_active_prompt () {
        destroy_password_dialog ();
        destroy_confirm_dialog ();

        if (active_cancel_callback != null) {
            confirm_result = CANCEL;
            responded_password = null;
            var cb = (owned) active_cancel_callback;
            cb ();
        }
    }

    private void destroy_confirm_dialog () {
        if (confirm_dialog != null) {
            if (confirm_response_id != 0 && SignalHandler.is_connected (confirm_dialog, confirm_response_id)) {
                SignalHandler.disconnect (confirm_dialog, confirm_response_id);
            }
            confirm_response_id = 0;

            confirm_dialog.destroy ();
            confirm_dialog = null;
        }
    }

    private void destroy_password_dialog () {
        if (password_dialog != null) {
            if (password_response_id != 0 && SignalHandler.is_connected (password_dialog, password_response_id)) {
                SignalHandler.disconnect (password_dialog, password_response_id);
            }
            password_response_id = 0;

            password_dialog.destroy ();
            password_dialog = null;
        }
    }
}
