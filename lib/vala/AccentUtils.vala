/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-GLib Pantheon / elementary OS 8 accent palette resolver and color math.
 * Reads org.gnome.desktop.interface (gtk-theme / accent-color) with exact
 * upstream elementary stylesheet tokens and arbitrary-RGB fallback derivation.
 */

namespace PantheonPlus {

    public struct AccentRgb {
        public double r;
        public double g;
        public double b;

        public AccentRgb (double r, double g, double b) {
            this.r = r.clamp (0.0, 1.0);
            this.g = g.clamp (0.0, 1.0);
            this.b = b.clamp (0.0, 1.0);
        }

        public static AccentRgb from_hex (uint32 hex) {
            return AccentRgb (
                ((hex >> 16) & 0xff) / 255.0,
                ((hex >> 8) & 0xff) / 255.0,
                (hex & 0xff) / 255.0
            );
        }

        public uint32 to_hex () {
            uint32 ri = (uint32) Math.round (r.clamp (0.0, 1.0) * 255.0);
            uint32 gi = (uint32) Math.round (g.clamp (0.0, 1.0) * 255.0);
            uint32 bi = (uint32) Math.round (b.clamp (0.0, 1.0) * 255.0);
            return (ri << 16) | (gi << 8) | bi;
        }

        public static AccentRgb mix (AccentRgb a, AccentRgb b, double t) {
            double k = t.clamp (0.0, 1.0);
            return AccentRgb (
                a.r + (b.r - a.r) * k,
                a.g + (b.g - a.g) * k,
                a.b + (b.b - a.b) * k
            );
        }

        public double relative_luminance () {
            double lr = r <= 0.03928 ? r / 12.92 : Math.pow ((r + 0.055) / 1.055, 2.4);
            double lg = g <= 0.03928 ? g / 12.92 : Math.pow ((g + 0.055) / 1.055, 2.4);
            double lb = b <= 0.03928 ? b / 12.92 : Math.pow ((b + 0.055) / 1.055, 2.4);
            return 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
        }
    }

    public struct AccentPalette {
        public string name;
        public uint32 c100;
        public uint32 c300;
        public uint32 c500;
        public uint32 c700;
        public uint32 c900;

        public AccentRgb rgb100 () { return AccentRgb.from_hex (c100); }
        public AccentRgb rgb300 () { return AccentRgb.from_hex (c300); }
        public AccentRgb rgb500 () { return AccentRgb.from_hex (c500); }
        public AccentRgb rgb700 () { return AccentRgb.from_hex (c700); }
        public AccentRgb rgb900 () { return AccentRgb.from_hex (c900); }

        public bool is_light_fill () {
            // Banana yellow etc. benefit from dark ink over c500 pills
            return rgb500 ().relative_luminance () > 0.48;
        }

        public AccentRgb pill_fg () {
            return is_light_fill () ? AccentRgb.from_hex (0x332100) : AccentRgb (1.0, 1.0, 1.0);
        }

        public AccentRgb pill_label_fg () {
            if (is_light_fill ()) {
                return AccentRgb.mix (AccentRgb.from_hex (0x332100), rgb900 (), 0.35);
            }
            return AccentRgb.mix (AccentRgb (1.0, 1.0, 1.0), rgb100 (), 0.35);
        }

        public AccentRgb pill_top (bool dark) {
            // Blueberry: light -> #52a3f6 (~mix(c500, c300, 0.62)), dark -> #4998ee (~mix(c500, c300, 0.38))
            return AccentRgb.mix (rgb500 (), rgb300 (), dark ? 0.38 : 0.62);
        }

        public AccentRgb pill_bottom (bool dark) {
            return rgb500 ();
        }

        public AccentRgb pill_border (bool dark) {
            return dark ? rgb900 () : rgb700 ();
        }

        public AccentRgb preedit_color (bool dark) {
            return dark ? rgb300 () : rgb700 ();
        }

        public static AccentPalette for_name (string raw_name) {
            string key = raw_name.strip ().ascii_down ();
            switch (key) {
                case "banana":
                case "yellow":
                    return AccentPalette () {
                        name = "banana",
                        c100 = 0xfff394, c300 = 0xffe16b, c500 = 0xf9c440, c700 = 0xd48e15, c900 = 0xad5f00
                    };
                case "bubblegum":
                case "pink":
                    return AccentPalette () {
                        name = "bubblegum",
                        c100 = 0xfe9ab8, c300 = 0xf4679d, c500 = 0xde3e80, c700 = 0xbc245d, c900 = 0x910e38
                    };
                case "cocoa":
                    return AccentPalette () {
                        name = "cocoa",
                        c100 = 0xa3907c, c300 = 0x8a715e, c500 = 0x715344, c700 = 0x57392d, c900 = 0x3d211b
                    };
                case "grape":
                case "purple":
                    return AccentPalette () {
                        name = "grape",
                        c100 = 0xe4c6fa, c300 = 0xcd9ef7, c500 = 0xa56de2, c700 = 0x7239b3, c900 = 0x452981
                    };
                case "latte":
                    return AccentPalette () {
                        name = "latte",
                        c100 = 0xefdfc4, c300 = 0xe7c591, c500 = 0xcfa25e, c700 = 0xb6802e, c900 = 0x804b00
                    };
                case "lime":
                case "green":
                    return AccentPalette () {
                        name = "lime",
                        c100 = 0xd1ff82, c300 = 0x9bdb4d, c500 = 0x68b723, c700 = 0x3a9104, c900 = 0x206b00
                    };
                case "mint":
                case "teal":
                    return AccentPalette () {
                        name = "mint",
                        c100 = 0x89ffdd, c300 = 0x43d6b5, c500 = 0x28bca3, c700 = 0x0e9a83, c900 = 0x007367
                    };
                case "orange":
                    return AccentPalette () {
                        name = "orange",
                        c100 = 0xffc27d, c300 = 0xffa154, c500 = 0xf37329, c700 = 0xcc3b02, c900 = 0xa62100
                    };
                case "slate":
                    return AccentPalette () {
                        name = "slate",
                        c100 = 0x95a3ab, c300 = 0x667885, c500 = 0x485a6c, c700 = 0x273445, c900 = 0x0e141f
                    };
                case "strawberry":
                case "red":
                    return AccentPalette () {
                        name = "strawberry",
                        c100 = 0xff8c82, c300 = 0xed5353, c500 = 0xc6262e, c700 = 0xa10705, c900 = 0x7a0000
                    };
                case "blueberry":
                case "blue":
                default:
                    return AccentPalette () {
                        name = "blueberry",
                        c100 = 0x8cd5ff, c300 = 0x64baff, c500 = 0x3689e6, c700 = 0x0d52bf, c900 = 0x002e99
                    };
            }
        }

        public static bool is_known_name (string raw_name) {
            string key = raw_name.strip ().ascii_down ();
            switch (key) {
                case "banana":
                case "yellow":
                case "blueberry":
                case "blue":
                case "bubblegum":
                case "pink":
                case "cocoa":
                case "grape":
                case "purple":
                case "latte":
                case "lime":
                case "green":
                case "mint":
                case "teal":
                case "orange":
                case "slate":
                case "strawberry":
                case "red":
                    return true;
                default:
                    return false;
            }
        }

        public static AccentPalette from_rgb (uint8 r, uint8 g, uint8 b) {
            if (r == 0 && g == 0 && b == 0) {
                return for_name ("blueberry");
            }
            var base_c = AccentRgb (r / 255.0, g / 255.0, b / 255.0);
            var white = AccentRgb (1.0, 1.0, 1.0);
            var black = AccentRgb (0.0, 0.0, 0.0);
            return AccentPalette () {
                name = "custom",
                c100 = AccentRgb.mix (base_c, white, 0.50).to_hex (),
                c300 = AccentRgb.mix (base_c, white, 0.25).to_hex (),
                c500 = base_c.to_hex (),
                c700 = AccentRgb.mix (base_c, black, 0.25).to_hex (),
                c900 = AccentRgb.mix (base_c, black, 0.45).to_hex ()
            };
        }

        public static AccentPalette resolve_from_settings (GLib.Settings? iface_settings,
                                                           uint8 fallback_r = 0,
                                                           uint8 fallback_g = 0,
                                                           uint8 fallback_b = 0) {
            if (iface_settings != null) {
                var schema = iface_settings.settings_schema;
                if (schema != null && schema.has_key ("gtk-theme")) {
                    string gtk_theme = iface_settings.get_string ("gtk-theme").strip ();
                    const string PREFIX = "io.elementary.stylesheet.";
                    if (gtk_theme.has_prefix (PREFIX)) {
                        string flavor = gtk_theme.substring (PREFIX.length);
                        if (is_known_name (flavor)) {
                            return for_name (flavor);
                        }
                    }
                }
                if (schema != null && schema.has_key ("accent-color")) {
                    string accent = iface_settings.get_string ("accent-color").strip ();
                    if (is_known_name (accent)) {
                        return for_name (accent);
                    }
                }
            }
            return from_rgb (fallback_r, fallback_g, fallback_b);
        }
    }
}
