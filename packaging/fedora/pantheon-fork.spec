Name:           pantheon-fork
Version:        8.6.2
Release:        1%{?dist}
Summary:        Unified Pantheon 8.x desktop environment fork
License:        GPL-3.0-or-later AND MIT
URL:            https://github.com/lolo-desu/pantheon-fork
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  gcc gcc-c++ meson ninja-build pkgconfig python3 vala wayland-protocols-devel
BuildRequires:  gcr-devel gee-devel granite-7-devel gtk4-devel json-glib-devel
BuildRequires:  mutter-devel NetworkManager-libnm-devel libnotify-devel polkit-devel pulseaudio-libs-devel

Provides:       gala wingpanel pantheon-dock pantheon-notifications xdg-desktop-portal-pantheon pantheon-polkit-agent
Conflicts:      gala wingpanel pantheon-dock pantheon-notifications xdg-desktop-portal-pantheon pantheon-polkit-agent

%description
Unified monorepo fork of elementary OS Pantheon 8.x desktop components
(Gala, Wingpanel, Dock, Notifications, Portals, Polkit Agent, DateTime,
Sound) with integrated plugins, companion apps, and themes.

%prep
%autosetup

%build
./scripts/build-all.sh --prefix=%{_prefix} --libdir=%{_lib} --build-dir=%{_builddir}/pf-build --destdir=%{buildroot}

%install
# Staged directly into %{buildroot} during %build.

%files
%{_bindir}/*
%{_libdir}/*
%{_datadir}/*
%license LICENSE
