project (
    'pantheon-plus',
    'vala', 'c',
    version: '1.0.0',
    meson_version: '>= 0.58.0'
)

switchboard_dep = dependency ('switchboard-3')
switchboard_plugsdir = switchboard_dep.get_variable (pkgconfig: 'plugsdir')

gtk_dep = dependency ('gtk4')
granite_dep = dependency ('granite-7')
gee_dep = dependency ('gee-0.8')
gio_dep = dependency ('gio-2.0')
gio_unix_dep = dependency ('gio-unix-2.0')
glib_dep = dependency ('glib-2.0')
gobject_dep = dependency ('gobject-2.0')
pango_dep = dependency ('pango')
posix_dep = meson.get_compiler ('vala').find_library ('posix')

shared_module (
    meson.project_name (),
    'src/ConfigStore.vala',
    'src/Widgets.vala',
    'src/Plug.vala',
    dependencies: [
        switchboard_dep,
        gtk_dep,
        granite_dep,
        gee_dep,
        gio_dep,
        gio_unix_dep,
        glib_dep,
        gobject_dep,
        pango_dep,
        posix_dep,
    ],
    install: true,
    install_dir: join_paths (switchboard_plugsdir, 'personal')
)
