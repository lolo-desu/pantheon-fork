/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Ultra-fast (~2ms) D-Bus trigger for Gala's compositor-native libpantheon-snip.so.
 * Calls org.pantheon.gala.Snip.Start() over session D-Bus; if the plugin is not
 * yet loaded in live Gala, seamlessly exec()s the legacy ~/.local/bin/pantheon-snip.
 */

#include <gio/gio.h>
#include <glib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define SNIP_BUS_NAME    "org.pantheon.gala.Snip"
#define SNIP_OBJECT_PATH "/org/pantheon/gala/Snip"
#define SNIP_IFACE       "org.pantheon.gala.Snip"
#define DBUS_TIMEOUT_MS  1500

static void exec_fallback (int argc, char **argv, gboolean skip_first_flag) {
    /* Prevent any delegation loop back from ~/.local/bin/pantheon-snip */
    g_setenv ("PANTHEON_SNIP_LEGACY", "1", TRUE);

    const char *home = g_get_home_dir ();
    char *local_bin = g_build_filename (home, ".local", "bin", "pantheon-snip", NULL);

    const char *target = NULL;
    if (g_file_test (local_bin, G_FILE_TEST_IS_EXECUTABLE)) {
        target = local_bin;
    }

    int start_idx = skip_first_flag ? 2 : 1;
    int extra = (argc > start_idx) ? (argc - start_idx) : 0;
    char **child_argv = g_new0 (char *, (gsize) (extra + 2));

    if (target != NULL) {
        child_argv[0] = (char *) target;
    } else {
        child_argv[0] = (char *) "pantheon-snip";
    }
    for (int i = 0; i < extra; i++) {
        child_argv[i + 1] = argv[start_idx + i];
    }
    child_argv[extra + 1] = NULL;

    if (target != NULL) {
        execv (target, child_argv);
    } else {
        execvp ("pantheon-snip", child_argv);
    }

    fprintf (stderr, "pantheon-snip-trigger: fallback pantheon-snip not found or not executable\n");
    g_free (child_argv);
    g_free (local_bin);
    _exit (127);
}

int main (int argc, char **argv) {
    if (argc >= 2) {
        if (strcmp (argv[1], "--fallback") == 0) {
            exec_fallback (argc, argv, TRUE);
        }
        if (strcmp (argv[1], "--help") == 0 || strcmp (argv[1], "-h") == 0) {
            printf ("Usage: pantheon-snip-trigger [--cancel | --status | --fallback]\n"
                    "Triggers compositor-native Gala Snip (org.pantheon.gala.Snip) in <3ms,\n"
                    "falling back automatically to ~/.local/bin/pantheon-snip if not loaded.\n");
            return 0;
        }
    }

    GError *err = NULL;
    GDBusConnection *conn = g_bus_get_sync (G_BUS_TYPE_SESSION, NULL, &err);
    if (conn == NULL) {
        g_clear_error (&err);
        if (argc >= 2 && (strcmp (argv[1], "--cancel") == 0 || strcmp (argv[1], "--status") == 0)) {
            return 1;
        }
        exec_fallback (argc, argv, FALSE);
    }

    if (argc >= 2 && strcmp (argv[1], "--cancel") == 0) {
        GVariant *res = g_dbus_connection_call_sync (
            conn,
            SNIP_BUS_NAME,
            SNIP_OBJECT_PATH,
            SNIP_IFACE,
            "Cancel",
            NULL,
            NULL,
            G_DBUS_CALL_FLAGS_NO_AUTO_START,
            DBUS_TIMEOUT_MS,
            NULL,
            &err
        );
        int code = (res != NULL) ? 0 : 1;
        if (res != NULL) {
            g_variant_unref (res);
        }
        g_clear_error (&err);
        g_object_unref (conn);
        return code;
    }

    if (argc >= 2 && strcmp (argv[1], "--status") == 0) {
        GVariant *res = g_dbus_connection_call_sync (
            conn,
            SNIP_BUS_NAME,
            SNIP_OBJECT_PATH,
            SNIP_IFACE,
            "IsActive",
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
        gboolean active = FALSE;
        g_variant_get (res, "(b)", &active);
        printf ("%s\n", active ? "active" : "inactive");
        g_variant_unref (res);
        g_object_unref (conn);
        return 0;
    }

    /* Any unknown CLI flag passes through to legacy pantheon-snip */
    if (argc >= 2) {
        g_object_unref (conn);
        exec_fallback (argc, argv, FALSE);
    }

    GVariant *res = g_dbus_connection_call_sync (
        conn,
        SNIP_BUS_NAME,
        SNIP_OBJECT_PATH,
        SNIP_IFACE,
        "Start",
        NULL,
        G_VARIANT_TYPE ("(b)"),
        G_DBUS_CALL_FLAGS_NO_AUTO_START,
        DBUS_TIMEOUT_MS,
        NULL,
        &err
    );

    if (res != NULL) {
        gboolean started = FALSE;
        g_variant_get (res, "(b)", &started);
        g_variant_unref (res);
        g_object_unref (conn);
        if (started) {
            return 0;
        }
        exec_fallback (argc, argv, FALSE);
    }

    /* org.pantheon.gala.Snip not yet loaded in live Gala -> seamless fallback */
    g_clear_error (&err);
    g_object_unref (conn);
    exec_fallback (argc, argv, FALSE);
    return 0;
}
