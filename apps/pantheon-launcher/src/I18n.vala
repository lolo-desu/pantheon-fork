/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Upgrade-safe zh_CN localization layer for pantheon-launcher and
 * upstream pop-launcher 1.x plugin outputs / context menus.
 */

namespace PantheonLauncher {

    public class I18n : GLib.Object {

        public static bool is_zh () {
            string? lc_all = get_non_empty_env ("LC_ALL");
            if (lc_all != null) {
                return locale_is_zh (lc_all);
            }

            string? lc_messages = get_non_empty_env ("LC_MESSAGES");
            string? lang = get_non_empty_env ("LANG");
            string? effective = lc_messages ?? lang;

            if (effective != null && locale_is_posix_c (effective)) {
                return false;
            }

            string? language = get_non_empty_env ("LANGUAGE");
            if (language != null) {
                foreach (unowned string part in language.split (":")) {
                    string clean = part.strip ();
                    if (clean.length > 0) {
                        return locale_is_zh (clean);
                    }
                }
            }

            if (effective != null) {
                return locale_is_zh (effective);
            }

            return false;
        }

        public static string tr (string en, string zh) {
            return is_zh () ? zh : en;
        }

        private static string? get_non_empty_env (string key) {
            unowned string? val = Environment.get_variable (key);
            if (val == null) {
                return null;
            }
            string trimmed = val.strip ();
            return (trimmed.length > 0) ? trimmed : null;
        }

        private static bool locale_is_posix_c (string loc) {
            string lower = loc.down ();
            return lower == "c" || lower == "posix" || lower.has_prefix ("c.");
        }

        private static bool locale_is_zh (string loc) {
            string lower = loc.down ();
            return lower == "zh" ||
                   lower.has_prefix ("zh_") ||
                   lower.has_prefix ("zh-") ||
                   lower.has_prefix ("zh.");
        }

        public static void localize_search_item (SearchItem item) {
            if (!is_zh () || item.is_notice) {
                return;
            }

            string cat = "";
            if (item.category_icon != null && item.category_icon.kind == IconKind.NAME) {
                cat = item.category_icon.value;
            }

            switch (cat) {
                case "system-help-symbolic":
                    localize_help_item (item);
                    return;
                case "system-search":
                    localize_web_item (item);
                    return;
                case "utilities-terminal":
                    localize_terminal_or_script_item (item);
                    return;
                case "multimedia-volume-control":
                    localize_pulse_item (item);
                    return;
                case "x-office-spreadsheet":
                    localize_calc_item (item);
                    return;
                case "new-window-symbolic":
                    localize_desktop_entry_item (item);
                    return;
                default:
                    // Fallback match for plugin outputs without standard category_icon
                    localize_terminal_or_script_item (item);
                    localize_pulse_item (item);
                    return;
            }
        }

        private static void localize_help_item (SearchItem item) {
            string name = item.name.strip ();
            switch (name) {
                case "Calculator with unit conversion (uses Qalculate! expressions)":
                    item.name = "计算器与单位换算（Qalculate! 表达式）";
                    item.description = "语法：= <表达式>\n示例：= 10 J / (196x^2) = 4 kW/s";
                    return;
                case "File navigation with tab autocomplete":
                    item.name = "文件目录浏览（支持 Tab 补全）";
                    item.description = "语法：{ / | ~/ }\n示例：~/Documents";
                    return;
                case "File search":
                    item.name = "文件搜索";
                    item.description = "语法：find <文件名>\n示例：find my-document.odt";
                    return;
                case "Recently-opened document search":
                    item.name = "最近打开的文档";
                    item.description = "语法：recent <文件名>\n示例：recent my-document.odt";
                    return;
                case "Terminal or background commands":
                    item.name = "运行终端或后台命令";
                    item.description = "语法：{ run | t: | : } <命令>\n示例：run htop";
                    return;
                case "Web search":
                    item.name = "网页搜索";
                    item.description = "语法：{ ddg | google | wiki | ... } <关键词>\n示例：google Linux";
                    return;
                case "COSMIC Windows":
                    item.name = "COSMIC 活动窗口";
                    item.description = "切换或管理当前打开的 COSMIC 窗口";
                    return;
                case "Desktop Entries":
                    item.name = "桌面应用";
                    item.description = "搜索并启动已安装的桌面应用";
                    return;
                case "Pop Shell Windows":
                    item.name = "活动窗口";
                    item.description = "快速切换或关闭当前打开的窗口";
                    return;
                case "PulseAudio Volume Control":
                    item.name = "音量控制";
                    item.description = "调节系统音量与切换静音";
                    return;
                case "Scripts":
                    item.name = "系统脚本";
                    item.description = "以启动器选项运行电源或自定义脚本";
                    return;
                default:
                    if (item.description.length > 0) {
                        item.description = item.description
                            .replace ("Syntax: ", "语法：")
                            .replace ("Example: ", "示例：");
                    }
                    return;
            }
        }

        private static void localize_web_item (SearchItem item) {
            string raw = item.name.strip ();
            int colon = raw.index_of (": ");
            if (colon > 0) {
                string engine = raw.substring (0, colon).strip ();
                string query = raw.substring (colon + 2);
                string url = item.description.down ();
                string? zh_engine = translate_web_engine (engine, url);
                if (zh_engine != null) {
                    item.name = "%s：%s".printf (zh_engine, query);
                } else {
                    item.name = "%s：%s".printf (engine, query);
                }
                return;
            }

            if (raw.has_prefix ("Search ")) {
                item.name = "搜索：%s".printf (raw.substring ("Search ".length));
            }
        }

        private static string? translate_web_engine (string engine, string url_lower) {
            switch (engine) {
                case "Search":
                    if (url_lower.contains ("google.com")) {
                        return "Google 搜索";
                    }
                    return "网页搜索";
                case "Images":
                    if (url_lower.contains ("google.com")) {
                        return "Google 图片";
                    }
                    return "图片搜索";
                case "Maps":
                    if (url_lower.contains ("google.com")) {
                        return "Google 地图";
                    }
                    return "地图搜索";
                case "News":
                    if (url_lower.contains ("google.com")) {
                        return "Google 新闻";
                    }
                    return "新闻搜索";
                case "Google Search":
                    return "Google 搜索";
                case "Google Scholar":
                    return "Google 学术";
                case "DuckDuckGo":
                    return "DuckDuckGo 搜索";
                case "Bing":
                    return "必应搜索";
                case "Brave Search":
                    return "Brave 搜索";
                case "Ecosia Search":
                    return "Ecosia 搜索";
                case "Kagi Search":
                    return "Kagi 搜索";
                case "Startpage":
                    return "Startpage 搜索";
                case "Wikipedia":
                    return "维基百科";
                case "Arch Wiki":
                    return "Arch Wiki";
                case "GitHub":
                    return "GitHub 搜索";
                case "GitHub Gist":
                    return "GitHub Gist";
                case "YouTube":
                    return "YouTube 搜索";
                case "Amazon":
                    return "亚马逊搜索";
                case "AliExpress":
                    return "速卖通搜索";
                case "Open Website":
                    return "打开网站";
                case "Mozilla Developer Network":
                    return "MDN 文档";
                case "Stack Overflow":
                    return "Stack Overflow";
                case "Flathub":
                    return "Flathub 应用";
                case "Yahoo!":
                    return "雅虎搜索";
                case "DEV Community":
                    return "DEV 社区";
                case "reddit":
                    return "Reddit 搜索";
                case "Crates.io":
                    return "Crates.io";
                case "Lib.rs":
                    return "Lib.rs";
                case "Docs.rs":
                    return "Docs.rs 文档";
                case "Libraries.io":
                    return "Libraries.io";
                case "npm":
                    return "npm 搜索";
                case "Bandcamp":
                    return "Bandcamp";
                case "SoundCloud":
                    return "SoundCloud";
                case "Twitch":
                    return "Twitch";
                case "ArXiv":
                    return "arXiv 论文";
                case "Fedex":
                    return "联邦快递查询";
                case "UPS":
                    return "UPS 快递查询";
                default:
                    return null;
            }
        }

        private static void localize_terminal_or_script_item (SearchItem item) {
            string desc_lower = item.description.strip ().down ();
            if (desc_lower == "run command in terminal" ||
                desc_lower == "execute command in terminal" ||
                desc_lower == "execute in terminal") {
                item.description = "在终端中运行命令";
                return;
            }
            if (desc_lower == "run command in background" ||
                desc_lower == "run in background" ||
                desc_lower == "execute in background") {
                item.description = "在后台运行命令";
                return;
            }
            if (desc_lower == "run command" || desc_lower == "execute command") {
                item.description = "运行命令";
                return;
            }

            // Built-in pop-launcher scripts (/usr/lib/pop-launcher/scripts/*)
            string name = item.name.strip ();
            switch (name) {
                case "Enter BIOS":
                    item.name = "进入 BIOS";
                    if (desc_lower == "reboot into bios") {
                        item.description = "重启并进入 BIOS / UEFI 设置";
                    }
                    return;
                case "Lock":
                    item.name = "锁定屏幕";
                    if (desc_lower == "lock the screen") {
                        item.description = "锁定当前桌面会话";
                    }
                    return;
                case "Log Out":
                    item.name = "注销";
                    if (desc_lower == "log out to the login screen") {
                        item.description = "注销并返回登录界面";
                    }
                    return;
                case "Restart":
                    item.name = "重新启动";
                    if (desc_lower == "reboot the system") {
                        item.description = "重新启动计算机";
                    }
                    return;
                case "Power off":
                    item.name = "关机";
                    if (desc_lower == "shut down the system") {
                        item.description = "关闭计算机电源";
                    }
                    return;
                case "Suspend":
                    item.name = "挂起";
                    if (desc_lower == "suspend the system") {
                        item.description = "将系统挂起（睡眠）";
                    }
                    return;
                case "Switch to Compute Graphics":
                    item.name = "切换至计算显卡模式";
                    item.description = "核显负责显示输出，独显用于 CUDA / OpenCL 计算";
                    return;
                case "Switch to NVIDIA Graphics":
                    item.name = "切换至 NVIDIA 独显模式";
                    item.description = "始终使用 NVIDIA 独立显卡进行显示与渲染";
                    return;
                case "Switch to Hybrid Graphics":
                    item.name = "切换至混合显卡模式";
                    item.description = "核显负责显示输出，应用按需调用独立显卡";
                    return;
                case "Switch to Integrated Graphics":
                    item.name = "切换至集成显卡模式";
                    item.description = "仅使用集成显卡进行显示与应用渲染";
                    return;
                default:
                    return;
            }
        }

        private static void localize_pulse_item (SearchItem item) {
            string name = item.name.strip ();
            string desc = item.description.strip ();
            string desc_lower = desc.down ();

            switch (name) {
                case "Volume Up":
                case "Raise Volume":
                    item.name = "调高音量";
                    break;
                case "Volume Down":
                case "Lower Volume":
                    item.name = "调低音量";
                    break;
                case "Toggle Mute":
                    item.name = "切换静音";
                    break;
                case "Mute":
                    item.name = "静音";
                    break;
                case "Unmute":
                    item.name = "取消静音";
                    break;
                case "Mute Microphone":
                case "Toggle Microphone Mute":
                    item.name = "切换麦克风静音";
                    break;
                default:
                    break;
            }

            if (desc_lower == "silence and unsilence the default audio sink") {
                item.description = "静音或取消静音默认音频输出设备";
            } else if (desc_lower == "silence and unsilence the default audio source") {
                item.description = "静音或取消静音默认音频输入设备";
            } else if (desc_lower.has_prefix ("raise volume ")) {
                string delta = desc.substring ("Raise volume ".length).strip ();
                item.description = "将系统音量提高 %s".printf (delta);
            } else if (desc_lower.has_prefix ("lower volume ")) {
                string delta = desc.substring ("Lower volume ".length).strip ();
                item.description = "将系统音量降低 %s".printf (delta);
            }
        }

        private static void localize_calc_item (SearchItem item) {
            string name_lower = item.name.strip ().down ();
            if (name_lower == "qalc command is not installed") {
                item.name = "未安装 qalc 计算引擎";
            } else if (name_lower.has_prefix ("qalc command failed to spawn")) {
                item.name = "无法启动 qalc 计算引擎";
            }
        }

        private static void localize_desktop_entry_item (SearchItem item) {
            string desc = item.description.strip ();
            if (desc.length == 0) {
                return;
            }

            // pop-launcher desktop_entries prefixes descriptions with "<Source> - <Comment>"
            // or bare "<Source>" when Comment is absent.
            int sep = desc.index_of (" - ");
            if (sep > 0) {
                string src = desc.substring (0, sep).strip ();
                string rest = desc.substring (sep + 3).strip ();
                string? zh_src = translate_entry_source_prefix (src);
                if (zh_src != null) {
                    item.description = (rest.length > 0)
                        ? "%s · %s".printf (zh_src, rest)
                        : zh_src;
                }
                return;
            }

            string? zh_bare = translate_entry_source_bare (desc);
            if (zh_bare != null) {
                item.description = zh_bare;
            }
        }

        private static string? translate_entry_source_prefix (string src) {
            switch (src) {
                case "System":
                    return "系统";
                case "Local":
                    return "本地";
                case "Local (System)":
                    return "本地（系统）";
                case "Flatpak":
                    return "Flatpak";
                case "Flatpak (System)":
                    return "Flatpak（系统）";
                case "Nix":
                    return "Nix";
                case "Nix (System)":
                    return "Nix（系统）";
                case "Snap":
                    return "Snap";
                case "Snap (System)":
                    return "Snap（系统）";
                default:
                    return null;
            }
        }

        private static string? translate_entry_source_bare (string src) {
            switch (src) {
                case "System":
                    return "系统应用";
                case "Local":
                    return "本地应用";
                case "Local (System)":
                    return "本地应用（系统）";
                case "Flatpak":
                    return "Flatpak 应用";
                case "Flatpak (System)":
                    return "Flatpak 应用（系统）";
                case "Nix":
                    return "Nix 应用";
                case "Nix (System)":
                    return "Nix 应用（系统）";
                case "Snap":
                    return "Snap 应用";
                case "Snap (System)":
                    return "Snap 应用（系统）";
                default:
                    return null;
            }
        }

        public static string localize_context_option (string raw) {
            if (!is_zh ()) {
                return raw;
            }

            string trimmed = raw.strip ();
            if (trimmed.length == 0) {
                return raw;
            }

            string lower = trimmed.down ();
            switch (lower) {
                case "qalculate! manual":
                    return "Qalculate! 使用手册";
                case "launch using discrete graphics card":
                case "launch using dedicated graphics card":
                    return "使用独立显卡启动";
                case "launch using discrete graphics card (default)":
                case "launch using dedicated graphics card (default)":
                    return "使用独立显卡启动（默认）";
                case "launch using integrated graphics card":
                    return "使用集成显卡启动";
                case "launch using integrated graphics card (default)":
                    return "使用集成显卡启动（默认）";
                case "open containing folder":
                    return "打开所在文件夹";
                case "open folder":
                    return "打开文件夹";
                case "open in terminal":
                    return "在终端中打开";
                case "open terminal here":
                    return "在此打开终端";
                case "copy":
                    return "复制";
                case "copy path":
                    return "复制路径";
                case "copy to clipboard":
                    return "复制到剪贴板";
                case "close":
                case "close window":
                case "quit":
                    return "关闭窗口";
                case "new window":
                case "new-window":
                    return "新建窗口";
                case "new private window":
                case "new-private-window":
                    return "新建隐私窗口";
                case "new incognito window":
                case "new-incognito-window":
                    return "新建无痕窗口";
                case "new tab":
                case "new-tab":
                    return "新建标签页";
                case "new document":
                case "new-document":
                    return "新建文档";
                case "new empty window":
                case "new-empty-window":
                    return "新建空白窗口";
                case "open profile manager":
                case "open-profile-manager":
                    return "打开配置文件管理器";
                case "new window as administrator":
                    return "新建管理员窗口";
                case "settings":
                case "preferences":
                    return "设置";
                default:
                    break;
            }

            // Dynamic switcheroo-control GPU option: "Launch using <GPU Name>" / "... (default)"
            if (lower.has_prefix ("launch using ")) {
                string gpu = trimmed.substring ("Launch using ".length).strip ();
                if (gpu.down ().has_suffix (" (default)")) {
                    string base_gpu = gpu.substring (0, gpu.length - " (default)".length).strip ();
                    return "使用 %s 启动（默认）".printf (base_gpu);
                }
                return "使用 %s 启动".printf (gpu);
            }

            return raw;
        }
    }
}
