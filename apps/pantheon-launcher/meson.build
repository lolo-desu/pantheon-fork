project(
  'pantheon-launcher',
  'vala', 'c',
  version: '1.0.0',
  meson_version: '>= 0.58.0',
)

gtk4_dep = dependency('gtk4')
granite_dep = dependency('granite-7')
pantheon_wayland_dep = dependency('pantheon-wayland-1')
json_glib_dep = dependency('json-glib-1.0')
gio_unix_dep = dependency('gio-unix-2.0')
gio_dep = dependency('gio-2.0')

cc = meson.get_compiler('c')
m_dep = cc.find_library('m', required: false)

executable(
  'pantheon-launcher',
  files(
    'src/Config.vala',
    'src/DockOrder.vala',
    'src/I18n.vala',
    'src/Models.vala',
    'src/DesktopLauncher.vala',
    'src/LauncherService.vala',
    'src/PopShellFallbackBridge.vala',
    'src/ResultRow.vala',
    'src/LauncherWindow.vala',
    'src/Main.vala',
  ),
  dependencies: [
    gtk4_dep,
    granite_dep,
    pantheon_wayland_dep,
    json_glib_dep,
    gio_unix_dep,
    m_dep,
  ],
  install: true,
  install_dir: get_option('bindir'),
)

executable(
  'pantheon-launcher-trigger',
  files('src/trigger.c'),
  dependencies: [gio_dep],
  install: true,
  install_dir: get_option('bindir'),
)
