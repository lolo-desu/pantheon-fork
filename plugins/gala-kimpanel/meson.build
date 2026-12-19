project('gala-kimpanel', 'c', 'vala',
    version: '1.0.0',
    license: 'GPL-3.0-or-later',
    meson_version: '>= 0.64.0',
)

fs = import('fs')
cc = meson.get_compiler('c')

gala_dep = dependency('gala', version: '>= 8.0.0')

# Dynamically discover installed libmutter-<N> via pkg-config --list-all (newest-first),
# honoring -Dmutter_api=<N> override and falling back to known API list.
mutter_api_opt = get_option('mutter_api')
mutter_candidates = []
if mutter_api_opt != ''
    mutter_candidates = [mutter_api_opt]
else
    pkg_config = find_program('pkg-config', required: false)
    if pkg_config.found()
        pc_probe = run_command(
            'sh', '-c',
            '"$1" --list-all 2>/dev/null | sed -n "s/^libmutter-\\([0-9][0-9]*\\)[[:space:]].*/\\1/p" | sort -rn | uniq',
            '--', pkg_config.full_path(),
            check: false,
        )
        if pc_probe.returncode() == 0
            foreach line : pc_probe.stdout().strip().split('\n')
                api = line.strip()
                if api != '' and not mutter_candidates.contains(api)
                    mutter_candidates += api
                endif
            endforeach
        endif
    endif
    foreach fallback_api : ['52', '51', '19', '18', '17', '16', '15', '14', '13', '12']
        if not mutter_candidates.contains(fallback_api)
            mutter_candidates += fallback_api
        endif
    endforeach
endif

mutter_api = ''
libmutter_dep = dependency('', required: false)
foreach api : mutter_candidates
    cand = dependency('libmutter-' + api, required: false)
    if cand.found()
        mutter_api = api
        libmutter_dep = cand
        break
    endif
endforeach

if not libmutter_dep.found()
    error('Could not find any supported libmutter development package (tried: ' + ', '.join(mutter_candidates) + '). Pass -Dmutter_api=<N> to override.')
endif

mutter_dep = [
    libmutter_dep,
    dependency('mutter-cogl-' + mutter_api),
    dependency('mutter-clutter-' + mutter_api),
]
mutter_mtk_dep = dependency('mutter-mtk-' + mutter_api, required: false)
if mutter_mtk_dep.found()
    mutter_dep += mutter_mtk_dep
endif

mutter_typelib_dir = libmutter_dep.get_variable(
    pkgconfig: 'typelibdir',
    default_value: libmutter_dep.get_variable(
        pkgconfig: 'pkglibdir',
        default_value: libmutter_dep.get_variable(pkgconfig: 'libdir', default_value: ''),
    ),
)

glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
gio_dep = dependency('gio-2.0')
gio_unix_dep = dependency('gio-unix-2.0')
gee_dep = dependency('gee-0.8')
cairo_dep = dependency('cairo')
pango_dep = dependency('pango')
pangocairo_dep = dependency('pangocairo')
m_dep = cc.find_library('m', required: false)

c_flags = [
    '-DCLUTTER_ENABLE_COMPOSITOR_API',
    '-DCLUTTER_ENABLE_EXPERIMENTAL_API',
    '-DCOGL_ENABLE_EXPERIMENTAL_API',
    '-DCOGL_ENABLE_EXPERIMENTAL_2_0_API',
]

# Prefer system-installed Mutter VAPIs; fall back to shared top-level vapi/mutter-<api>/.
shared_vapi_dir = meson.current_source_dir() / '..' / '..' / 'vapi' / ('mutter-' + mutter_api)
local_vapi_dir = meson.current_source_dir() / 'vapi'
mutter_vapi_name = 'libmutter-' + mutter_api + '.vapi'
has_usr_local_vapi = fs.exists('/usr/local/share/vala/vapi' / mutter_vapi_name)
has_system_vapi = (
    fs.exists('/usr/share/vala/vapi' / mutter_vapi_name)
    or has_usr_local_vapi
)

vala_flags = ['--define=HAS_MUTTER' + mutter_api, '--pkg=posix', '--hide-internal']
if mutter_api.to_int() >= 16
    vala_flags += ['--define=HAS_MUTTER48']
endif
if has_usr_local_vapi
    vala_flags += ['--vapidir=/usr/local/share/vala/vapi']
    message('Using /usr/local/share/vala/vapi Mutter ' + mutter_api + ' VAPIs')
elif not has_system_vapi and fs.exists(shared_vapi_dir / mutter_vapi_name)
    vala_flags += ['--vapidir=' + shared_vapi_dir]
    message('Using shared bundled Mutter ' + mutter_api + ' VAPIs from ' + shared_vapi_dir)
elif not has_system_vapi and fs.exists(local_vapi_dir / mutter_vapi_name)
    vala_flags += ['--vapidir=' + local_vapi_dir]
    message('Using local bundled Mutter ' + mutter_api + ' VAPIs from ' + local_vapi_dir)
else
    message('Using system Mutter ' + mutter_api + ' VAPIs')
endif

shared_vala_dir = meson.current_source_dir() / '..' / '..' / 'lib' / 'vala'
shared_hidpi_utils = fs.copyfile(shared_vala_dir / 'HiDpiUtils.vala', 'HiDpiUtils.vala')
shared_settings_conf = fs.copyfile(shared_vala_dir / 'SettingsConf.vala', 'SettingsConf.vala')
shared_accent_utils = fs.copyfile(shared_vala_dir / 'AccentUtils.vala', 'AccentUtils.vala')

plugin_sources = [
    shared_hidpi_utils,
    shared_settings_conf,
    shared_accent_utils,
    files(
        'src/Theme.vala',
        'src/Renderer.vala',
        'src/DBusService.vala',
        'src/TrayBridge.vala',
        'src/PopupActor.vala',
        'src/Main.vala',
    ),
]

# Compute install_rpath dynamically from gala libdir + mutter private libdir
rpath_dirs = []
local_gala_dir = join_paths(get_option('prefix'), get_option('libdir'), 'gala')
rpath_dirs += local_gala_dir

gala_pc_libdir = gala_dep.get_variable(pkgconfig: 'libdir', default_value: '')
if gala_pc_libdir != '' and not rpath_dirs.contains(gala_pc_libdir)
    rpath_dirs += gala_pc_libdir
endif
if mutter_typelib_dir != '' and not rpath_dirs.contains(mutter_typelib_dir)
    rpath_dirs += mutter_typelib_dir
endif

shared_module('kimpanel',
    plugin_sources,
    dependencies: [
        gala_dep,
        mutter_dep,
        glib_dep,
        gobject_dep,
        gio_dep,
        gio_unix_dep,
        gee_dep,
        dependency('gdk-pixbuf-2.0'),
        cairo_dep,
        pango_dep,
        pangocairo_dep,
        m_dep,
    ],
    vala_args: vala_flags,
    c_args: c_flags,
    install_rpath: ':'.join(rpath_dirs),
    install: true,
    install_dir: join_paths(get_option('libdir'), 'gala', 'plugins'),
)

# Standalone preview renderer (not installed) sharing Theme.vala + Renderer.vala verbatim
executable('gala-kimpanel-preview',
    [
        shared_hidpi_utils,
        shared_settings_conf,
        shared_accent_utils,
        files(
            'src/Theme.vala',
            'src/Renderer.vala',
            'src/PreviewMain.vala',
        ),
    ],
    dependencies: [
        glib_dep,
        gobject_dep,
        gio_dep,
        cairo_dep,
        pango_dep,
        pangocairo_dep,
        m_dep,
    ],
    install: false,
)
