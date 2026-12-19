/*
 * Plug.vala — Native elementary OS 8 System Settings (Switchboard 3) plug for Pantheon Plus.
 * Integrates directly into Settings -> Personal -> Pantheon Plus.
 */

namespace PantheonPlusPlug {

    public class Plug : Switchboard.Plug {
        private ConfigStore store;
        private Gtk.Paned? main_paned = null;
        private Gtk.Stack? stack = null;
        private Switchboard.SettingsSidebar? sidebar = null;

        private bool loading = false;
        private uint radius_debounce_id = 0;
        private uint kimpanel_debounce_id = 0;

        // Window & Rounded Corners widgets
        private Gtk.DropDown win_btn_layout_dd;
        private Gtk.Switch rc_enabled_sw;
        private Gtk.Scale rc_radius_scale;
        private Gtk.Label rc_radius_lbl;
        private Gtk.Switch rc_overview_sw;
        private Gtk.Switch rc_shadows_sw;
        private Gtk.DropDown rc_border_dd;
        private Gtk.Switch mutter_primary_sw;
        private Gtk.Switch mutter_super_sw;

        // Panel & Control Center widgets
        private Gtk.Switch control_center_sw;
        private Gtk.DropDown panel_clock_pos_dd;
        private Gtk.DropDown clock_format_dd;
        private Gtk.DropDown panel_idle_bg_dd;
        private Gtk.DropDown panel_idle_fg_dd;
        private Gtk.DropDown panel_max_mode_dd;
        private Gtk.Switch tray_mono_sw;
        private Gtk.Switch hide_app_icon_sw;
        private Gtk.Switch wp_popover_anim_sw;
        private Gtk.Switch wp_touch_black_sw;
        private Gtk.Switch wp_overlap_autohide_sw;

        // Dock & Tray widgets
        private Gtk.Switch dock_hover_zoom_sw;
        private Gtk.Switch dock_pull_window_sw;
        private Gtk.Switch dock_click_min_sw;
        private Gtk.Switch dock_ws_dot_sw;
        private Gtk.Switch dock_ws_del_sw;
        private Gtk.Switch dock_wake_sw;
        private Gtk.Switch dock_dot_sw;
        private Gtk.Switch tray_click_sw;

        // Input & Productivity widgets
        private Gtk.Scale kp_font_scale;
        private Gtk.Label kp_font_lbl;
        private Gtk.Scale kp_size_scale;
        private Gtk.Label kp_size_lbl;
        private Gtk.Scale kp_padx_scale;
        private Gtk.Label kp_padx_lbl;
        private Gtk.Scale kp_pady_scale;
        private Gtk.Label kp_pady_lbl;
        private Gtk.Switch kp_blur_sw;
        private Gtk.Switch quickphrase_sw;
        private Gtk.Switch launcher_sw;
        private Gtk.DropDown launcher_shortcut_dd;
        private Gtk.Switch launcher_backdrop_sw;
        private Gtk.Switch clip_sw;

        // Appearance & Power widgets
        private Gtk.Switch icon_theme_sw;
        private Gtk.FontDialogButton ui_font_btn;
        private Gtk.FontDialogButton mono_font_btn;
        private Gtk.DropDown idle_delay_dd;
        private Gtk.Switch caffeine_sw;
        private Gtk.DropDown caffeine_dur_dd;
        private Gtk.DropDown caffeine_mode_dd;

        // Status page lists
        private Gtk.ListBox gala_status_list;
        private Gtk.ListBox wingpanel_status_list;
        private Gtk.ListBox services_status_list;

        private const string[] WIN_BTN_KEYS = {
            "close:maximize",
            "close:minimize,maximize",
            "close,minimize,maximize:",
            ":minimize,maximize,close"
        };
        private const string[] WIN_BTN_LABELS = {
            "elementary 默认（左关右大）",
            "elementary 完整（左关右小大）",
            "macOS 风格（左侧）",
            "Windows 风格（右侧）"
        };

        private const string[] BORDER_ALPHA_KEYS = { "auto", "0.0", "0.18", "0.45" };
        private const string[] BORDER_ALPHA_LABELS = { "自动（推荐）", "关闭", "细腻（0.18）", "清晰（0.45）" };

        private const string[] CLOCK_POS_KEYS = { "center", "right" };
        private const string[] CLOCK_POS_LABELS = { "居中（默认）", "右侧（macOS 风格）" };

        private const string[] CLOCK_FMT_KEYS = { "12h", "24h" };
        private const string[] CLOCK_FMT_LABELS = { "12 小时制", "24 小时制" };

        private const string[] PANEL_BG_KEYS = { "auto", "transparent", "frosted-dark", "frosted-light" };
        private const string[] PANEL_BG_LABELS = { "随壁纸自动", "完全透明", "半透明深色", "半透明浅色" };

        private const string[] PANEL_FG_KEYS = { "auto", "white", "black" };
        private const string[] PANEL_FG_LABELS = { "随壁纸自动", "白色", "黑色" };

        private const string[] PANEL_MAX_KEYS = { "auto", "light", "dark" };
        private const string[] PANEL_MAX_LABELS = { "跟随系统浅色/深色", "浅色（黑字）", "深色（白字）" };

        private const string[] LAUNCHER_KEYS = { "<Super>space", "<Super>slash", "<Alt>space", "<Super>r" };
        private const string[] LAUNCHER_LABELS = { "Super + Space", "Super + /", "Alt + Space", "Super + R" };

        private const uint[] IDLE_SECS = { 0, 300, 600, 900, 1800 };
        private const string[] IDLE_LABELS = { "从不", "5 分钟", "10 分钟", "15 分钟", "30 分钟" };

        private const int[] CAFF_DURS = { 0, 30, 60, 120, 240 };
        private const string[] CAFF_DUR_LABELS = { "一直开启", "30 分钟", "1 小时", "2 小时", "4 小时" };

        private const string[] CAFF_MODE_KEYS = { "idle-sleep", "sleep-only" };
        private const string[] CAFF_MODE_LABELS = { "防止熄屏与休眠", "仅防止自动休眠" };

        public Plug () {
            var settings = new Gee.TreeMap<string, string?> (null, null);
            settings.set ("personal/pantheon-plus", null);
            settings.set ("personal/pantheon-plus/windows", "windows");
            settings.set ("personal/pantheon-plus/panel", "panel");
            settings.set ("personal/pantheon-plus/dock", "dock");
            settings.set ("personal/pantheon-plus/input", "input");
            settings.set ("personal/pantheon-plus/appearance", "appearance");
            settings.set ("personal/pantheon-plus/status", "status");

            Object (
                category: Category.PERSONAL,
                code_name: "pantheon-plus",
                display_name: "Pantheon Plus",
                description: "窗口按钮与圆角、顶栏控制中心、Dock 与输入法增强",
                icon: "pantheon-plus",
                supported_settings: settings
            );

            store = new ConfigStore ();
        }

        public override Gtk.Widget get_widget () {
            if (main_paned == null) {
                build_ui ();
                load_all_state ();
            }
            return main_paned;
        }

        public override void shown () {
            if (main_paned != null) {
                load_all_state ();
            }
        }

        public override void hidden () {}

        public override void search_callback (string location) {
            if (stack != null && location.length > 0) {
                stack.visible_child_name = location;
            }
        }

        public override async Gee.TreeMap<string, string> search (string search) {
            var results = new Gee.TreeMap<string, string> (null, null);
            results.set ("%s → 窗口按钮排布 (macOS / Windows / elementary)".printf (display_name), "windows");
            results.set ("%s → 全局窗口圆角".printf (display_name), "windows");
            results.set ("%s → 控制中心指示器".printf (display_name), "panel");
            results.set ("%s → 顶栏时间位置（居中 / 右侧）".printf (display_name), "panel");
            results.set ("%s → 顶栏背景与模糊".printf (display_name), "panel");
            results.set ("%s → Dock 与托盘交互".printf (display_name), "dock");
            results.set ("%s → Fcitx5 候选框样式".printf (display_name), "input");
            results.set ("%s → 快速启动器与剪贴板".printf (display_name), "input");
            results.set ("%s → 图标主题、字体与咖啡因".printf (display_name), "appearance");
            results.set ("%s → 组件与插件状态".printf (display_name), "status");
            return results;
        }

        // ---- UI Construction ----

        private void build_ui () {
            stack = new Gtk.Stack () {
                hexpand = true,
                vexpand = true,
                transition_type = Gtk.StackTransitionType.NONE
            };

            var p_windows = build_windows_page ();
            var p_panel = build_panel_page ();
            var p_dock = build_dock_page ();
            var p_input = build_input_page ();
            var p_appearance = build_appearance_page ();
            var p_status = build_status_page ();

            stack.add_titled (p_windows, "windows", p_windows.title);
            stack.add_titled (p_panel, "panel", p_panel.title);
            stack.add_titled (p_dock, "dock", p_dock.title);
            stack.add_titled (p_input, "input", p_input.title);
            stack.add_titled (p_appearance, "appearance", p_appearance.title);
            stack.add_titled (p_status, "status", p_status.title);

            sidebar = new Switchboard.SettingsSidebar (stack) {
                show_title_buttons = true
            };

            main_paned = new Gtk.Paned (Gtk.Orientation.HORIZONTAL) {
                start_child = sidebar,
                end_child = stack,
                resize_start_child = false,
                shrink_start_child = false,
                shrink_end_child = false,
                hexpand = true,
                vexpand = true
            };
        }

        private Page build_windows_page () {
            var page = new Page (
                "窗口与按钮",
                "按钮排布与全局圆角",
                "preferences-desktop-workspaces",
                "桌面与外观"
            );

            var btn_sec = page.add_section ("窗口控制按钮");
            win_btn_layout_dd = UiHelpers.add_dropdown_row (
                btn_sec,
                "最大化、最小化与关闭按钮排布",
                WIN_BTN_LABELS,
                "同步生效于系统窗口标题栏与 GTK 应用"
            );
            win_btn_layout_dd.notify["selected"].connect (() => {
                if (loading) return;
                uint idx = win_btn_layout_dd.selected;
                if (idx < WIN_BTN_KEYS.length) {
                    store.set_window_button_layout (WIN_BTN_KEYS[idx]);
                }
            });

            var rc_sec = page.add_section ("全局窗口圆角");
            rc_enabled_sw = UiHelpers.add_switch_row (rc_sec, "启用全局窗口圆角");
            rc_enabled_sw.notify["active"].connect (() => { if (!loading) save_rounded_corners (false); });

            rc_radius_scale = UiHelpers.add_scale_row (rc_sec, "圆角半径", 0.0, 24.0, 1.0, 0, out rc_radius_lbl);
            rc_radius_scale.add_mark (10.0, Gtk.PositionType.BOTTOM, null);
            rc_radius_scale.value_changed.connect (() => {
                int r = (int) Math.round (rc_radius_scale.get_value ());
                rc_radius_lbl.label = "%d px".printf (r);
                if (loading) return;
                if (radius_debounce_id != 0) Source.remove (radius_debounce_id);
                radius_debounce_id = Timeout.add (140, () => {
                    radius_debounce_id = 0;
                    save_rounded_corners (true);
                    return Source.REMOVE;
                });
            });

            rc_overview_sw = UiHelpers.add_switch_row (rc_sec, "概览模式保留最大化圆角");
            rc_overview_sw.notify["active"].connect (() => { if (!loading) save_rounded_corners (false); });

            rc_shadows_sw = UiHelpers.add_switch_row (rc_sec, "保留 CSD 外阴影");
            rc_shadows_sw.notify["active"].connect (() => { if (!loading) save_rounded_corners (false); });

            rc_border_dd = UiHelpers.add_dropdown_row (rc_sec, "窗口细描边", BORDER_ALPHA_LABELS);
            rc_border_dd.notify["selected"].connect (() => { if (!loading) save_rounded_corners (false); });

            var wm_sec = page.add_section ("工作区");
            mutter_primary_sw = UiHelpers.add_switch_row (wm_sec, "仅主屏启用多工作区");
            mutter_primary_sw.notify["active"].connect (() => {
                if (loading) return;
                var s = ConfigStore.get_gsettings ("org.gnome.mutter");
                if (s != null && ConfigStore.gsettings_has_key ("org.gnome.mutter", "workspaces-only-on-primary")) {
                    s.set_boolean ("workspaces-only-on-primary", mutter_primary_sw.active);
                }
            });

            mutter_super_sw = UiHelpers.add_switch_row (wm_sec, "单击 Super 键进入多任务概览");
            mutter_super_sw.notify["active"].connect (() => {
                if (loading) return;
                var s = ConfigStore.get_gsettings ("org.gnome.mutter");
                if (s != null && ConfigStore.gsettings_has_key ("org.gnome.mutter", "overlay-key")) {
                    s.set_string ("overlay-key", mutter_super_sw.active ? "Super_L" : "");
                }
            });

            return page;
        }

        private Page build_panel_page () {
            var page = new Page (
                "顶栏与控制中心",
                "控制中心、时间与顶栏样式",
                "preferences-desktop-display",
                "桌面与外观"
            );

            var cc_sec = page.add_section ("控制中心与时间");
            control_center_sw = UiHelpers.add_switch_row (
                cc_sec,
                "启用合并控制中心",
                "合并音量、网络与快捷控制的 Pantheon 原生控制中心（保留独立蓝牙与最右通知）"
            );
            control_center_sw.notify["active"].connect (on_panel_conf_changed);

            panel_clock_pos_dd = UiHelpers.add_dropdown_row (cc_sec, "顶栏时间位置", CLOCK_POS_LABELS);
            panel_clock_pos_dd.notify["selected"].connect (on_panel_conf_changed);

            clock_format_dd = UiHelpers.add_dropdown_row (cc_sec, "时间制式", CLOCK_FMT_LABELS);
            clock_format_dd.notify["selected"].connect (() => {
                if (loading) return;
                uint idx = clock_format_dd.selected;
                if (idx < CLOCK_FMT_KEYS.length) {
                    ConfigStore.set_clock_format (CLOCK_FMT_KEYS[idx]);
                }
            });

            var look_sec = page.add_section ("顶栏外观");
            panel_idle_bg_dd = UiHelpers.add_dropdown_row (look_sec, "桌面顶栏背景", PANEL_BG_LABELS);
            panel_idle_bg_dd.notify["selected"].connect (on_panel_conf_changed);

            panel_idle_fg_dd = UiHelpers.add_dropdown_row (look_sec, "桌面顶栏文字与图标", PANEL_FG_LABELS);
            panel_idle_fg_dd.notify["selected"].connect (on_panel_conf_changed);

            panel_max_mode_dd = UiHelpers.add_dropdown_row (look_sec, "最大化顶栏样式", PANEL_MAX_LABELS);
            panel_max_mode_dd.notify["selected"].connect (on_panel_conf_changed);

            tray_mono_sw = UiHelpers.add_switch_row (look_sec, "托盘图标统一单色");
            tray_mono_sw.notify["active"].connect (on_panel_conf_changed);

            hide_app_icon_sw = UiHelpers.add_switch_row (look_sec, "隐藏「应用程序」图标");
            hide_app_icon_sw.notify["active"].connect (() => {
                if (!loading) store.set_hide_app_icon (hide_app_icon_sw.active);
            });

            var beh_sec = page.add_section ("顶栏行为");
            wp_popover_anim_sw = UiHelpers.add_switch_row (beh_sec, "顶栏菜单悬停连贯切换");
            wp_popover_anim_sw.notify["active"].connect (on_panel_conf_changed);

            wp_touch_black_sw = UiHelpers.add_switch_row (beh_sec, "窗口贴近顶栏时切换实底");
            wp_touch_black_sw.notify["active"].connect (on_panel_conf_changed);

            wp_overlap_autohide_sw = UiHelpers.add_switch_row (beh_sec, "窗口越过顶栏时自动隐藏");
            wp_overlap_autohide_sw.notify["active"].connect (on_panel_conf_changed);

            var reload_btn = page.add_button ("重载顶栏");
            reload_btn.clicked.connect (() => ConfigStore.restart_wingpanel ());

            return page;
        }

        private Page build_dock_page () {
            var page = new Page (
                "Dock 与托盘",
                "手势、工作区与托盘联动",
                "preferences-desktop",
                "桌面与外观"
            );

            var ux_sec = page.add_section ("Dock 交互");
            dock_hover_zoom_sw = UiHelpers.add_switch_row (ux_sec, "图标悬停微缩放");
            dock_hover_zoom_sw.notify["active"].connect (on_panel_conf_changed);

            dock_pull_window_sw = UiHelpers.add_switch_row (ux_sec, "图标上拉展开窗口");
            dock_pull_window_sw.notify["active"].connect (on_panel_conf_changed);

            dock_click_min_sw = UiHelpers.add_switch_row (ux_sec, "点击前台图标最小化");
            dock_click_min_sw.notify["active"].connect (on_panel_conf_changed);

            var ws_sec = page.add_section ("工作区与托盘");
            dock_ws_dot_sw = UiHelpers.add_switch_row (ws_sec, "工作区激活指示点");
            dock_ws_dot_sw.notify["active"].connect (on_panel_conf_changed);

            dock_ws_del_sw = UiHelpers.add_switch_row (ws_sec, "中键关闭虚拟桌面");
            dock_ws_del_sw.notify["active"].connect (on_panel_conf_changed);

            dock_wake_sw = UiHelpers.add_switch_row (ws_sec, "单击 Dock 图标唤醒托盘应用");
            dock_wake_sw.notify["active"].connect (on_panel_conf_changed);

            dock_dot_sw = UiHelpers.add_switch_row (ws_sec, "托盘常驻应用显示运行点");
            dock_dot_sw.notify["active"].connect (on_panel_conf_changed);

            tray_click_sw = UiHelpers.add_switch_row (ws_sec, "托盘图标左键直开窗口");
            tray_click_sw.notify["active"].connect (on_panel_conf_changed);

            var restart_btn = page.add_button ("重启 Dock");
            restart_btn.clicked.connect (() => ConfigStore.restart_dock ());

            return page;
        }

        private Page build_input_page () {
            var page = new Page (
                "输入法与效率",
                "候选框样式、启动器与剪贴板",
                "preferences-desktop-keyboard",
                "输入与体验"
            );

            var ime_sec = page.add_section ("Fcitx5 候选框");
            kp_font_scale = UiHelpers.add_scale_row (ime_sec, "字体大小", 7.5, 24.0, 0.5, 1, out kp_font_lbl);
            kp_font_scale.add_mark (7.5, Gtk.PositionType.BOTTOM, null);
            kp_font_scale.add_mark (12.0, Gtk.PositionType.BOTTOM, null);
            kp_font_scale.value_changed.connect (on_kimpanel_slider_changed);

            kp_size_scale = UiHelpers.add_scale_row (ime_sec, "候选框缩放", 0.70, 1.80, 0.05, 2, out kp_size_lbl);
            kp_size_scale.add_mark (1.0, Gtk.PositionType.BOTTOM, null);
            kp_size_scale.value_changed.connect (on_kimpanel_slider_changed);

            kp_padx_scale = UiHelpers.add_scale_row (ime_sec, "水平内边距", 3.0, 28.0, 1.0, 0, out kp_padx_lbl);
            kp_padx_scale.add_mark (3.0, Gtk.PositionType.BOTTOM, null);
            kp_padx_scale.value_changed.connect (on_kimpanel_slider_changed);

            kp_pady_scale = UiHelpers.add_scale_row (ime_sec, "垂直内边距", 1.0, 20.0, 1.0, 0, out kp_pady_lbl);
            kp_pady_scale.add_mark (1.0, Gtk.PositionType.BOTTOM, null);
            kp_pady_scale.value_changed.connect (on_kimpanel_slider_changed);

            kp_blur_sw = UiHelpers.add_switch_row (ime_sec, "候选框背景模糊");
            kp_blur_sw.notify["active"].connect (() => { if (!loading) commit_kimpanel_settings (); });

            quickphrase_sw = UiHelpers.add_switch_row (ime_sec, "禁用 Win+~ 快速输入");
            quickphrase_sw.notify["active"].connect (() => {
                if (!loading) store.set_quickphrase_disabled (quickphrase_sw.active);
            });

            var prod_sec = page.add_section ("快速启动器与剪贴板");
            launcher_sw = UiHelpers.add_switch_row (prod_sec, "启用快速启动器");
            launcher_sw.notify["active"].connect (() => {
                if (loading) return;
                bool en = launcher_sw.active;
                ConfigStore.set_user_service_enabled ("pantheon-launcher.service", en);
                uint idx = launcher_shortcut_dd.selected;
                string accel = (idx < LAUNCHER_KEYS.length) ? LAUNCHER_KEYS[idx] : "<Super>space";
                ConfigStore.apply_launcher_shortcut (en, accel);
                var upd = new Gee.HashMap<string, string> ();
                upd.set ("launcher_enabled", en ? "true" : "false");
                ConfigStore.update_kv (store.settings_conf_path, upd);
            });

            launcher_shortcut_dd = UiHelpers.add_dropdown_row (prod_sec, "启动器快捷键", LAUNCHER_LABELS);
            launcher_shortcut_dd.notify["selected"].connect (() => {
                if (loading) return;
                uint idx = launcher_shortcut_dd.selected;
                if (idx < LAUNCHER_KEYS.length) {
                    ConfigStore.apply_launcher_shortcut (launcher_sw.active, LAUNCHER_KEYS[idx]);
                    var upd = new Gee.HashMap<string, string> ();
                    upd.set ("launcher_shortcut", LAUNCHER_KEYS[idx]);
                    ConfigStore.update_kv (store.settings_conf_path, upd);
                }
            });

            launcher_backdrop_sw = UiHelpers.add_switch_row (prod_sec, "启动器背景变暗遮罩");
            launcher_backdrop_sw.notify["active"].connect (() => {
                if (loading) return;
                var upd = new Gee.HashMap<string, string> ();
                upd.set ("launcher_backdrop_dim", launcher_backdrop_sw.active ? "true" : "false");
                ConfigStore.update_kv (store.settings_conf_path, upd);
            });

            clip_sw = UiHelpers.add_switch_row (prod_sec, "剪贴板历史服务 (Win+V)");
            clip_sw.notify["active"].connect (() => {
                if (!loading) ConfigStore.set_user_service_enabled ("pantheon-clip.service", clip_sw.active);
            });

            var btn_launch = page.add_start_button ("打开启动器");
            btn_launch.clicked.connect (() => ConfigStore.run_detached ({ "/usr/local/bin/pantheon-launcher-trigger" }));

            var btn_clip = page.add_start_button ("打开剪贴板");
            btn_clip.clicked.connect (() => {
                string p = Path.build_filename (Environment.get_home_dir (), ".local", "bin", "pantheon-clip-ui");
                ConfigStore.run_detached ({ FileUtils.test (p, FileTest.IS_EXECUTABLE) ? p : "pantheon-clip-ui" });
            });

            var btn_snip = page.add_button ("区域截图");
            btn_snip.clicked.connect (() => ConfigStore.run_detached ({ "/usr/local/bin/pantheon-snip-trigger" }));

            return page;
        }

        private Page build_appearance_page () {
            var page = new Page (
                "外观与电源",
                "图标、字体与咖啡因防休眠",
                "preferences-desktop-theme",
                "输入与体验"
            );

            var look_sec = page.add_section ("图标与字体");
            icon_theme_sw = UiHelpers.add_switch_row (look_sec, "增强图标主题", "elementary-pantheon-milo");
            icon_theme_sw.notify["active"].connect (() => {
                if (loading) return;
                var s = ConfigStore.get_gsettings ("org.gnome.desktop.interface");
                if (s != null) {
                    s.set_string ("icon-theme", icon_theme_sw.active ? "elementary-pantheon-milo" : "elementary");
                }
            });

            ui_font_btn = new Gtk.FontDialogButton (new Gtk.FontDialog ()) {
                use_font = false
            };
            ui_font_btn.notify["font-desc"].connect (() => {
                if (loading || ui_font_btn.font_desc == null) return;
                string f = ui_font_btn.font_desc.to_string ();
                var s = ConfigStore.get_gsettings ("org.gnome.desktop.interface");
                if (s != null) {
                    s.set_string ("font-name", f);
                    s.set_string ("document-font-name", f);
                }
                var wm = ConfigStore.get_gsettings ("org.gnome.desktop.wm.preferences");
                if (wm != null && ConfigStore.gsettings_has_key ("org.gnome.desktop.wm.preferences", "titlebar-font")) {
                    var td = ui_font_btn.font_desc.copy ();
                    td.set_weight (Pango.Weight.BOLD);
                    wm.set_string ("titlebar-font", td.to_string ());
                }
                store.sync_gtk_ini_key ("gtk-font-name", f);
            });
            look_sec.append (UiHelpers.make_row ("界面字体", null, ui_font_btn));

            mono_font_btn = new Gtk.FontDialogButton (new Gtk.FontDialog ()) {
                use_font = false
            };
            mono_font_btn.notify["font-desc"].connect (() => {
                if (loading || mono_font_btn.font_desc == null) return;
                var s = ConfigStore.get_gsettings ("org.gnome.desktop.interface");
                if (s != null) {
                    s.set_string ("monospace-font-name", mono_font_btn.font_desc.to_string ());
                }
            });
            look_sec.append (UiHelpers.make_row ("等宽字体", null, mono_font_btn));

            var reset_btn = new Gtk.Button.with_label ("恢复默认");
            reset_btn.clicked.connect (() => {
                string ui_f = ConfigStore.pick_default_ui_font ();
                string mono_f = ConfigStore.pick_default_mono_font ();
                var s = ConfigStore.get_gsettings ("org.gnome.desktop.interface");
                if (s != null) {
                    s.set_string ("font-name", ui_f);
                    s.set_string ("document-font-name", ui_f);
                    s.set_string ("monospace-font-name", mono_f);
                }
                var wm = ConfigStore.get_gsettings ("org.gnome.desktop.wm.preferences");
                if (wm != null && ConfigStore.gsettings_has_key ("org.gnome.desktop.wm.preferences", "titlebar-font")) {
                    var td = Pango.FontDescription.from_string (ui_f);
                    td.set_weight (Pango.Weight.BOLD);
                    wm.set_string ("titlebar-font", td.to_string ());
                }
                store.sync_gtk_ini_key ("gtk-font-name", ui_f);
                load_all_state ();
            });
            look_sec.append (UiHelpers.make_row ("推荐字体预设", "IBM Plex Sans + 等宽字体", reset_btn));

            var pwr_sec = page.add_section ("电源与咖啡因");
            idle_delay_dd = UiHelpers.add_dropdown_row (pwr_sec, "无操作自动息屏", IDLE_LABELS);
            idle_delay_dd.notify["selected"].connect (() => {
                if (loading) return;
                uint idx = idle_delay_dd.selected;
                var s = ConfigStore.get_gsettings ("org.gnome.desktop.session");
                if (s != null && idx < IDLE_SECS.length && ConfigStore.gsettings_has_key ("org.gnome.desktop.session", "idle-delay")) {
                    s.set_uint ("idle-delay", IDLE_SECS[idx]);
                }
            });

            caffeine_sw = UiHelpers.add_switch_row (pwr_sec, "启用咖啡因防休眠");
            caffeine_sw.notify["active"].connect (on_caffeine_changed);

            caffeine_dur_dd = UiHelpers.add_dropdown_row (pwr_sec, "持续时长", CAFF_DUR_LABELS);
            caffeine_dur_dd.notify["selected"].connect (on_caffeine_opt_changed);

            caffeine_mode_dd = UiHelpers.add_dropdown_row (pwr_sec, "阻止范围", CAFF_MODE_LABELS);
            caffeine_mode_dd.notify["selected"].connect (on_caffeine_opt_changed);

            return page;
        }

        private Page build_status_page () {
            var page = new Page (
                "组件状态",
                "Gala、Wingpanel 与后台服务",
                "preferences-system",
                "系统"
            );

            gala_status_list = page.add_section ("Gala 合成器插件");
            wingpanel_status_list = page.add_section ("Wingpanel 顶栏指示器");
            services_status_list = page.add_section ("桌面组件与服务");

            var dir_btn = page.add_start_button ("打开配置目录");
            dir_btn.clicked.connect (() => {
                string d = Path.build_filename (store.config_home, "pantheon-plus");
                DirUtils.create_with_parents (d, 0755);
                ConfigStore.run_detached ({ "xdg-open", d });
            });

            var refresh_btn = page.add_button ("刷新状态");
            refresh_btn.clicked.connect (() => refresh_status ());

            return page;
        }

        // ---- State Loading & Saving ----

        private static uint find_str_index (string[] arr, string val, uint fallback = 0) {
            string low = val.strip ().down ();
            for (uint i = 0; i < arr.length; i++) {
                if (arr[i].down () == low) return i;
            }
            return fallback;
        }

        private void load_all_state () {
            loading = true;

            // Window button layout
            string cur_btn = store.get_window_button_layout ();
            win_btn_layout_dd.selected = find_str_index (WIN_BTN_KEYS, cur_btn, 0);

            // Rounded corners
            var rc = ConfigStore.read_kv (store.rounded_conf_path, true);
            rc_enabled_sw.active = ConfigStore.parse_bool (rc.get ("enabled"), true);
            double rad = ConfigStore.parse_double (rc.get ("radius"), 10.0, 0.0, 24.0);
            rc_radius_scale.set_value (rad);
            rc_radius_lbl.label = "%d px".printf ((int) Math.round (rad));
            rc_overview_sw.active = ConfigStore.parse_bool (rc.get ("round_in_overview"), true);
            rc_shadows_sw.active = ConfigStore.parse_bool (rc.get ("keep_csd_shadows"), true);
            rc_border_dd.selected = find_str_index (BORDER_ALPHA_KEYS, rc.get ("border_alpha") ?? "auto", 0);

            // Mutter
            var s_mutter = ConfigStore.get_gsettings ("org.gnome.mutter");
            if (s_mutter != null) {
                if (ConfigStore.gsettings_has_key ("org.gnome.mutter", "workspaces-only-on-primary")) {
                    mutter_primary_sw.active = s_mutter.get_boolean ("workspaces-only-on-primary");
                }
                if (ConfigStore.gsettings_has_key ("org.gnome.mutter", "overlay-key")) {
                    mutter_super_sw.active = (s_mutter.get_string ("overlay-key") == "Super_L");
                }
            }

            // Pantheon Plus settings.conf
            var pp = ConfigStore.read_kv (store.settings_conf_path, false);
            control_center_sw.active = ConfigStore.parse_bool (pp.get ("control_center_enabled"), false);
            panel_clock_pos_dd.selected = find_str_index (CLOCK_POS_KEYS, pp.get ("panel_clock_position") ?? "center", 0);
            panel_idle_bg_dd.selected = find_str_index (PANEL_BG_KEYS, pp.get ("panel_idle_bg_mode") ?? "auto", 0);
            panel_idle_fg_dd.selected = find_str_index (PANEL_FG_KEYS, pp.get ("panel_idle_fg_mode") ?? "auto", 0);
            panel_max_mode_dd.selected = find_str_index (PANEL_MAX_KEYS, pp.get ("panel_max_mode") ?? "auto", 0);
            tray_mono_sw.active = ConfigStore.parse_bool (pp.get ("tray_monochrome_icons"), true);
            hide_app_icon_sw.active = store.read_hide_app_icon ();
            wp_popover_anim_sw.active = ConfigStore.parse_bool (pp.get ("wingpanel_popover_animation"), true);
            wp_touch_black_sw.active = ConfigStore.parse_bool (pp.get ("wingpanel_touch_black"), true);
            wp_overlap_autohide_sw.active = ConfigStore.parse_bool (pp.get ("wingpanel_overlap_autohide"), true);

            // Dock
            dock_hover_zoom_sw.active = ConfigStore.parse_bool (pp.get ("dock_hover_zoom"), true);
            dock_pull_window_sw.active = ConfigStore.parse_bool (pp.get ("dock_pull_to_window"), true);
            dock_click_min_sw.active = ConfigStore.parse_bool (pp.get ("dock_click_minimize"), true);
            dock_ws_dot_sw.active = ConfigStore.parse_bool (pp.get ("dock_workspace_active_dot"), true);
            dock_ws_del_sw.active = ConfigStore.parse_bool (pp.get ("dock_workspace_middle_click_delete"), true);
            dock_wake_sw.active = ConfigStore.parse_bool (pp.get ("dock_tray_wake"), true);
            dock_dot_sw.active = ConfigStore.parse_bool (pp.get ("dock_tray_dot"), true);
            tray_click_sw.active = ConfigStore.parse_bool (pp.get ("tray_left_click_activate"), true);

            // Kimpanel
            double kp_font = ConfigStore.parse_double (pp.get ("kimpanel_font_size"), 0.0, 0.0, 24.0);
            kp_font_scale.set_value (kp_font < 8.0 ? 7.5 : kp_font);
            kp_font_lbl.label = kp_font < 8.0 ? "跟随" : "%.1f pt".printf (kp_font);

            double kp_scale = ConfigStore.parse_double (pp.get ("kimpanel_scale"), 1.0, 0.70, 1.80);
            kp_size_scale.set_value (kp_scale);
            kp_size_lbl.label = "%.2f×".printf (kp_scale);

            double kp_px = ConfigStore.parse_double (pp.get ("kimpanel_pad_x"), 0.0, 0.0, 28.0);
            kp_padx_scale.set_value (kp_px < 4.0 ? 3.0 : kp_px);
            kp_padx_lbl.label = kp_px < 4.0 ? "自动" : "%d px".printf ((int) Math.round (kp_px));

            double kp_py = ConfigStore.parse_double (pp.get ("kimpanel_pad_y"), 0.0, 0.0, 20.0);
            kp_pady_scale.set_value (kp_py < 2.0 ? 1.0 : kp_py);
            kp_pady_lbl.label = kp_py < 2.0 ? "自动" : "%d px".printf ((int) Math.round (kp_py));

            kp_blur_sw.active = ConfigStore.parse_bool (pp.get ("kimpanel_blur"), false);
            quickphrase_sw.active = store.read_quickphrase_disabled ();

            launcher_sw.active = ConfigStore.is_user_service_active ("pantheon-launcher.service");
            string cur_accel = ConfigStore.read_launcher_shortcut_from_gsettings () ?? pp.get ("launcher_shortcut") ?? "<Super>space";
            launcher_shortcut_dd.selected = find_str_index (LAUNCHER_KEYS, cur_accel, 0);
            launcher_backdrop_sw.active = ConfigStore.parse_bool (pp.get ("launcher_backdrop_dim"), false);
            clip_sw.active = ConfigStore.is_user_service_active ("pantheon-clip.service");

            // Interface (Clock, Icons, Fonts)
            var s_iface = ConfigStore.get_gsettings ("org.gnome.desktop.interface");
            if (s_iface != null) {
                if (ConfigStore.gsettings_has_key ("org.gnome.desktop.interface", "clock-format")) {
                    clock_format_dd.selected = (s_iface.get_string ("clock-format") == "24h") ? 1 : 0;
                }
                string theme = s_iface.get_string ("icon-theme");
                icon_theme_sw.active = (theme == "elementary-pantheon-milo" || theme == "elementary-pantheon-plus");

                string ui_f = s_iface.get_string ("font-name");
                if (ui_f.length > 0) ui_font_btn.font_desc = Pango.FontDescription.from_string (ui_f);
                string mono_f = s_iface.get_string ("monospace-font-name");
                if (mono_f.length > 0) mono_font_btn.font_desc = Pango.FontDescription.from_string (mono_f);
            }

            // Session & Caffeine
            var s_sess = ConfigStore.get_gsettings ("org.gnome.desktop.session");
            if (s_sess != null && ConfigStore.gsettings_has_key ("org.gnome.desktop.session", "idle-delay")) {
                uint cur_idle = s_sess.get_uint ("idle-delay");
                uint best_i = 0;
                uint best_d = uint.MAX;
                for (uint i = 0; i < IDLE_SECS.length; i++) {
                    uint d = (cur_idle > IDLE_SECS[i]) ? (cur_idle - IDLE_SECS[i]) : (IDLE_SECS[i] - cur_idle);
                    if (d < best_d) { best_d = d; best_i = i; }
                }
                idle_delay_dd.selected = best_i;
            }

            caffeine_sw.active = ConfigStore.is_caffeine_active ();
            string? caff_dur_str = pp.get ("caffeine_duration_minutes") ?? pp.get ("caffeine_duration_min");
            int caff_dur = int.parse (caff_dur_str ?? "0");
            uint caff_di = 0;
            for (uint i = 0; i < CAFF_DURS.length; i++) {
                if (CAFF_DURS[i] == caff_dur) { caff_di = i; break; }
            }
            caffeine_dur_dd.selected = caff_di;
            caffeine_mode_dd.selected = find_str_index (CAFF_MODE_KEYS, pp.get ("caffeine_mode") ?? "idle-sleep", 0);

            loading = false;
            refresh_status ();
        }

        private void save_rounded_corners (bool sync_css) {
            double r = Math.round (rc_radius_scale.get_value ());
            uint bi = rc_border_dd.selected;
            string bval = (bi < BORDER_ALPHA_KEYS.length) ? BORDER_ALPHA_KEYS[bi] : "auto";
            var upd = new Gee.HashMap<string, string> ();
            upd.set ("enabled", rc_enabled_sw.active ? "true" : "false");
            upd.set ("radius", "%.1f".printf (r));
            upd.set ("round_in_overview", rc_overview_sw.active ? "true" : "false");
            upd.set ("keep_csd_shadows", rc_shadows_sw.active ? "true" : "false");
            upd.set ("border_alpha", bval);
            ConfigStore.update_kv (store.rounded_conf_path, upd, "# gala-rounded-corners configuration", true);
            if (sync_css) {
                store.sync_gtk_css_radius (r);
            }
        }

        private void on_panel_conf_changed () {
            if (loading) return;
            var upd = new Gee.HashMap<string, string> ();
            upd.set ("control_center_enabled", control_center_sw.active ? "true" : "false");
            upd.set ("panel_clock_position", panel_clock_pos_dd.selected < CLOCK_POS_KEYS.length ? CLOCK_POS_KEYS[panel_clock_pos_dd.selected] : "center");
            upd.set ("panel_idle_bg_mode", panel_idle_bg_dd.selected < PANEL_BG_KEYS.length ? PANEL_BG_KEYS[panel_idle_bg_dd.selected] : "auto");
            upd.set ("panel_idle_fg_mode", panel_idle_fg_dd.selected < PANEL_FG_KEYS.length ? PANEL_FG_KEYS[panel_idle_fg_dd.selected] : "auto");
            upd.set ("panel_max_mode", panel_max_mode_dd.selected < PANEL_MAX_KEYS.length ? PANEL_MAX_KEYS[panel_max_mode_dd.selected] : "auto");
            upd.set ("tray_monochrome_icons", tray_mono_sw.active ? "true" : "false");
            upd.set ("wingpanel_popover_animation", wp_popover_anim_sw.active ? "true" : "false");
            upd.set ("wingpanel_touch_black", wp_touch_black_sw.active ? "true" : "false");
            upd.set ("wingpanel_overlap_autohide", wp_overlap_autohide_sw.active ? "true" : "false");
            upd.set ("dock_hover_zoom", dock_hover_zoom_sw.active ? "true" : "false");
            upd.set ("dock_pull_to_window", dock_pull_window_sw.active ? "true" : "false");
            upd.set ("dock_click_minimize", dock_click_min_sw.active ? "true" : "false");
            upd.set ("dock_workspace_active_dot", dock_ws_dot_sw.active ? "true" : "false");
            upd.set ("dock_workspace_middle_click_delete", dock_ws_del_sw.active ? "true" : "false");
            upd.set ("dock_tray_wake", dock_wake_sw.active ? "true" : "false");
            upd.set ("dock_tray_dot", dock_dot_sw.active ? "true" : "false");
            upd.set ("tray_left_click_activate", tray_click_sw.active ? "true" : "false");
            ConfigStore.update_kv (store.settings_conf_path, upd);
        }

        private void on_kimpanel_slider_changed () {
            double raw_f = Math.round (kp_font_scale.get_value () * 2.0) / 2.0;
            double sc = Math.round (kp_size_scale.get_value () * 20.0) / 20.0;
            int px = (int) Math.round (kp_padx_scale.get_value ());
            int py = (int) Math.round (kp_pady_scale.get_value ());

            kp_font_lbl.label = raw_f < 8.0 ? "跟随" : "%.1f pt".printf (raw_f);
            kp_size_lbl.label = "%.2f×".printf (sc);
            kp_padx_lbl.label = px < 4 ? "自动" : "%d px".printf (px);
            kp_pady_lbl.label = py < 2 ? "自动" : "%d px".printf (py);

            if (loading) return;
            if (kimpanel_debounce_id != 0) Source.remove (kimpanel_debounce_id);
            kimpanel_debounce_id = Timeout.add (60, () => {
                kimpanel_debounce_id = 0;
                commit_kimpanel_settings ();
                return Source.REMOVE;
            });
        }

        private void commit_kimpanel_settings () {
            double raw_f = Math.round (kp_font_scale.get_value () * 2.0) / 2.0;
            double sc = Math.round (kp_size_scale.get_value () * 20.0) / 20.0;
            int px = (int) Math.round (kp_padx_scale.get_value ());
            int py = (int) Math.round (kp_pady_scale.get_value ());
            var upd = new Gee.HashMap<string, string> ();
            upd.set ("kimpanel_font_size", raw_f < 8.0 ? "0" : "%.1f".printf (raw_f));
            upd.set ("kimpanel_scale", "%.2f".printf (sc));
            upd.set ("kimpanel_pad_x", (px < 4 ? 0 : px).to_string ());
            upd.set ("kimpanel_pad_y", (py < 2 ? 0 : py).to_string ());
            upd.set ("kimpanel_blur", kp_blur_sw.active ? "true" : "false");
            ConfigStore.update_kv (store.settings_conf_path, upd);
        }

        private void on_caffeine_opt_changed () {
            if (loading) return;
            int dur = (caffeine_dur_dd.selected < CAFF_DURS.length) ? CAFF_DURS[caffeine_dur_dd.selected] : 0;
            string mode = (caffeine_mode_dd.selected < CAFF_MODE_KEYS.length) ? CAFF_MODE_KEYS[caffeine_mode_dd.selected] : "idle-sleep";
            var upd = new Gee.HashMap<string, string> ();
            upd.set ("caffeine_duration_minutes", dur.to_string ());
            upd.set ("caffeine_mode", mode);
            ConfigStore.update_kv (store.settings_conf_path, upd);
            if (caffeine_sw.active) {
                ConfigStore.set_caffeine_active (true, dur, mode);
            }
        }

        private void on_caffeine_changed () {
            if (loading) return;
            int dur = (caffeine_dur_dd.selected < CAFF_DURS.length) ? CAFF_DURS[caffeine_dur_dd.selected] : 0;
            string mode = (caffeine_mode_dd.selected < CAFF_MODE_KEYS.length) ? CAFF_MODE_KEYS[caffeine_mode_dd.selected] : "idle-sleep";
            ConfigStore.set_caffeine_active (caffeine_sw.active, dur, mode);
        }

        private static void clear_listbox (Gtk.ListBox lb) {
            Gtk.Widget? child = lb.get_first_child ();
            while (child != null) {
                Gtk.Widget? next = child.get_next_sibling ();
                lb.remove (child);
                child = next;
            }
        }

        private void refresh_status () {
            var gala_pids = ConfigStore.find_pids_by_comm ("gala");
            var wp_pids = ConfigStore.find_pids_by_comm ("io.elementary.wingpanel");
            var dock_pids = ConfigStore.find_pids_by_comm ("io.elementary.dock");
            var gala_libs = ConfigStore.get_loaded_libs (gala_pids);
            var wp_libs = ConfigStore.get_loaded_libs (wp_pids);
            string wp_dir = ConfigStore.discover_wingpanel_dir ();

            clear_listbox (gala_status_list);
            string[,] gala_specs = {
                { "全局统一圆角着色器", "librounded-corners.so" },
                { "原生输入法候选面板", "libkimpanel.so" },
                { "合成器原生冻结截图", "libpantheon-snip.so" },
                { "Pop!_OS 窗口切换插件", "libpop-shell.so" },
                { "顶栏动态避让桥接", "libwingpanel-interface.so" }
            };
            for (int i = 0; i < gala_specs.length[0]; i++) {
                string name = gala_specs[i, 0];
                string so = gala_specs[i, 1];
                string p = ConfigStore.find_gala_plugin (so);
                bool loaded = gala_libs.contains (so);
                bool exists = FileUtils.test (p, FileTest.IS_REGULAR);
                string st = loaded ? "已加载" : (exists ? "已安装" : "未安装");
                string cls = loaded ? Granite.CssClass.SUCCESS : (exists ? Granite.CssClass.WARNING : Granite.CssClass.DIM);
                gala_status_list.append (UiHelpers.make_status_row (name, so, st, cls));
            }

            clear_listbox (wingpanel_status_list);
            string[,] wp_specs = {
                { "系统托盘与顶栏样式", "libtray.so" },
                { "原生合并控制中心", "libcontrolcenter.so" },
                { "中文自然时段时钟", "libdatetime.so" },
                { "音频与媒体控制", "libsound.so" }
            };
            for (int i = 0; i < wp_specs.length[0]; i++) {
                string name = wp_specs[i, 0];
                string so = wp_specs[i, 1];
                string p = Path.build_filename (wp_dir, so);
                bool loaded = wp_libs.contains (so);
                bool exists = FileUtils.test (p, FileTest.IS_REGULAR);
                string st = loaded ? "已加载" : (exists ? "待重载" : "未安装");
                string cls = loaded ? Granite.CssClass.SUCCESS : (exists ? Granite.CssClass.WARNING : Granite.CssClass.DIM);
                wingpanel_status_list.append (UiHelpers.make_status_row (name, so, st, cls));
            }

            clear_listbox (services_status_list);
            services_status_list.append (UiHelpers.make_status_row (
                "Pantheon Dock", "io.elementary.dock",
                dock_pids.size > 0 ? "运行中" : "未运行",
                dock_pids.size > 0 ? Granite.CssClass.SUCCESS : Granite.CssClass.DIM
            ));
            bool l_act = ConfigStore.is_user_service_active ("pantheon-launcher.service");
            services_status_list.append (UiHelpers.make_status_row (
                "快速启动器", "pantheon-launcher.service",
                l_act ? "运行中" : "已停止",
                l_act ? Granite.CssClass.SUCCESS : Granite.CssClass.DIM
            ));
            bool c_act = ConfigStore.is_user_service_active ("pantheon-clip.service");
            services_status_list.append (UiHelpers.make_status_row (
                "剪贴板服务 (Win+V)", "pantheon-clip.service",
                c_act ? "运行中" : "已停止",
                c_act ? Granite.CssClass.SUCCESS : Granite.CssClass.DIM
            ));
        }
    }
}

public Switchboard.Plug get_plug (Module module) {
    return new PantheonPlusPlug.Plug ();
}
