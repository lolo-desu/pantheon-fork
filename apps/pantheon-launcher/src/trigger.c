/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Ultra-fast (~2ms) C D-Bus trigger for pantheon-launcher.
 * Calls org.pantheon.Launcher.Toggle() over session D-Bus; if the resident
 * daemon is not running yet, falls back seamlessly to /usr/local/bin/pantheon-launcher.
 */

#include <gio/gio.h>
#include <glib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LAUNCHER_BUS_NAME    "org.pantheon.Launcher"
#define LAUNCHER_OBJECT_PATH "/org/pantheon/Launcher"
#define LAUNCHER_IFACE       "org.pantheon.Launcher"
#define DBUS_TIMEOUT_MS      1500

static void exec_fallback (int argc, char **argv) {
    const char *target = "/usr/local/bin/pantheon-launcher";
    char **child_argv = g_new0 (char *, (gsize) (argc + 1));

    if (g_file_test (target, G_FILE_TEST_IS_EXECUTABLE)) {
        child_argv[0] = (char *) target;
    } else {
        child_argv[0] = (char *) "pantheon-launcher";
    }
    for (int i = 1; i < argc; i++) {
        child_argv[i] = argv[i];
    }
    child_argv[argc] = NULL;

    if (g_file_test (target, G_FILE_TEST_IS_EXECUTABLE)) {
        execv (target, child_argv);
    } else {
        execvp ("pantheon-launcher", child_argv);
    }

    fprintf (stderr, "pantheon-launcher-trigger: pantheon-launcher not found or not executable\n");
    g_free (child_argv);
    _exit (127);
}

int main (int argc, char **argv) {
    const char *method = "Toggle";
    gboolean status_mode = FALSE;

    if (argc >= 2) {
        if (strcmp (argv[1], "--help") == 0 || strcmp (argv[1], "-h") == 0) {
            printf ("Usage: pantheon-launcher-trigger [--toggle | --show | --hide | --status | --reload]\n"
                    "Triggers resident pantheon-launcher (org.pantheon.Launcher) in ~2ms.\n");
            return 0;
        } else if (strcmp (argv[1], "--toggle") == 0) {
            method = "Toggle";
        } else if (strcmp (argv[1], "--show") == 0) {
            method = "Show";
        } else if (strcmp (argv[1], "--hide") == 0) {
            method = "Hide";
        } else if (strcmp (argv[1], "--reload") == 0) {
            method = "ReloadConfig";
        } else if (strcmp (argv[1], "--status") == 0) {
            status_mode = TRUE;
        } else {
            exec_fallback (argc, argv);
        }
    }

    GError *err = NULL;
    GDBusConnection *conn = g_bus_get_sync (G_BUS_TYPE_SESSION, NULL, &err);
    if (conn == NULL) {
        g_clear_error (&err);
        if (status_mode || strcmp (method, "Hide") == 0 || strcmp (method, "ReloadConfig") == 0) {
            return 1;
        }
        exec_fallback (argc, argv);
    }

    if (status_mode) {
        GVariant *res = g_dbus_connection_call_sync (
            conn,
            LAUNCHER_BUS_NAME,
            LAUNCHER_OBJECT_PATH,
            LAUNCHER_IFACE,
            "IsVisible",
            NULL,
            G_VARIANT_TYPE ("(b)"),
            G_DBUS_CALL_FLAGS_NO_AUTO_START,
            DBUS_TIMEOUT_MS,
            NULL,
            &err
        );
        if (res == NULL) {
            printf ("unavailable\n");
            g_clear_error (&err);
            g_object_unref (conn);
            return 1;
        }
        gboolean visible = FALSE;
        g_variant_get (res, "(b)", &visible);
        printf ("%s\n", visible ? "visible" : "hidden");
        g_variant_unref (res);
        g_object_unref (conn);
        return 0;
    }

    GVariant *res = g_dbus_connection_call_sync (
        conn,
        LAUNCHER_BUS_NAME,
        LAUNCHER_OBJECT_PATH,
        LAUNCHER_IFACE,
        method,
        NULL,
        NULL,
        G_DBUS_CALL_FLAGS_NO_AUTO_START,
        DBUS_TIMEOUT_MS,
        NULL,
        &err
    );

    if (res != NULL) {
        g_variant_unref (res);
        g_object_unref (conn);
        return 0;
    }

    g_clear_error (&err);
    g_object_unref (conn);

    if (strcmp (method, "Hide") == 0 || strcmp (method, "ReloadConfig") == 0) {
        return 1;
    }

    /* Resident daemon not running yet -> seamless fallback (omit trigger-only flags) */
    if (argc >= 2 && (strcmp (argv[1], "--toggle") == 0 || strcmp (argv[1], "--show") == 0)) {
        char *fallback_argv[] = { argv[0], NULL };
        exec_fallback (1, fallback_argv);
    }
    exec_fallback (argc, argv);
    return 0;
}
