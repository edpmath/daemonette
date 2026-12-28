Name:           daemonette
# NOTE: This Version is only a fallback for manual local builds.
# CI (and any build driven by the packaging scripts) overrides it with the
# real version declared in meson.build — the single source of truth.
Version:        1.0.0
Release:        1%{?dist}
Summary:        Daemonette GUI - GTK system tray client for the per-user daemon
License:        MIT
URL:            https://github.com/edpmath/daemonette
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  ninja-build
BuildRequires:  vala
BuildRequires:  gcc
BuildRequires:  gtk3-devel
BuildRequires:  libayatana-appindicator-gtk3-devel
BuildRequires:  json-glib-devel
BuildRequires:  libgee-devel
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  xorg-x11-server-Xvfb

Requires:       daemonette-cli = %{version}-%{release}
Requires:       gtk3
Requires:       libayatana-appindicator-gtk3

%description
Daemonette is an ultra-lightweight process manager for Linux, designed for
software developers and system administrators. This package installs the GTK
system tray GUI (AppIndicator). The GUI is a client of the per-user daemon
provided by daemonette-cli: it displays shared state and sends commands over
the control socket instead of owning service processes.

%package cli
Summary:        Daemonette headless daemon and command-line client
Requires:       glib2
Requires:       json-glib
Requires:       libgee
Recommends:     systemd
# Takes over the daemon, CLI, and unit files from the old monolithic package.
Obsoletes:      daemonette < %{version}-%{release}

%description cli
The per-user Daemonette supervisor (daemonette-daemon) owns service
processes, configuration, metrics, and logs, and ships the systemd user unit.
The daemonettectl client controls it over a Unix socket.
 .
 This package has no GTK, AppIndicator, or display dependency, so it works on
headless servers as well as desktop sessions.

%package full
Summary:        Daemonette full bundle (GUI, daemon, and CLI)
Provides:       daemonette = %{version}-%{release}
Provides:       daemonette-cli = %{version}-%{release}
Conflicts:      daemonette
Conflicts:      daemonette-cli
Obsoletes:      daemonette < %{version}-%{release}
Obsoletes:      daemonette-cli < %{version}-%{release}
Requires:       gtk3
Requires:       libayatana-appindicator-gtk3
Requires:       json-glib
Requires:       libgee
Recommends:     systemd

%description full
Installs the GTK GUI, the per-user daemon, the daemonettectl client, and the
systemd user unit in a single package. It provides and replaces both
daemonette and daemonette-cli, so one daemonette-full install covers every
use case. Use the split packages instead when you want only the headless
daemon and CLI.

%prep
%autosetup

%build
%meson
%meson_build

%install
%meson_install

%check
# GTK tests need an (X) display and no accessibility bridge: GitHub CI and
# minimal containers are headless, and gtk_init crashes there
# (g_param_spec_boxed assertion; AT-SPI fatal warning without NO_AT_BRIDGE).
# NOTE: keep NO_AT_BRIDGE in its own export line; the meson test macro
# expands on a separate command line, so it cannot be chained with "env".
# (Careful: do not mention macros inside comments; RPM expands them even there.)
export NO_AT_BRIDGE=1
xvfb-run -a meson test -C %{_vpath_builddir} --print-errorlogs

%files
%license LICENSE
%doc README.md README.es.md
%{_bindir}/daemonette
%{_datadir}/applications/io.github.edpmath.Daemonette.desktop
%{_datadir}/metainfo/io.github.edpmath.Daemonette.metainfo.xml
%{_datadir}/icons/hicolor/*/apps/daemonette.png

%files cli
%{_bindir}/daemonette-daemon
%{_bindir}/daemonettectl
%{_prefix}/lib/systemd/user/daemonette.service

%files full
%license LICENSE
%doc README.md README.es.md
%{_bindir}/daemonette
%{_bindir}/daemonette-daemon
%{_bindir}/daemonettectl
%{_prefix}/lib/systemd/user/daemonette.service
%{_datadir}/applications/io.github.edpmath.Daemonette.desktop
%{_datadir}/metainfo/io.github.edpmath.Daemonette.metainfo.xml
%{_datadir}/icons/hicolor/*/apps/daemonette.png

%changelog
* Mon Dec 28 2026 Elias Peraza <edp.matheus@gmail.com> - 1.5.2-1
- Release 1.5.2
* Sat Dec 26 2026 Elias Peraza <edp.matheus@gmail.com> - 1.5.1-1
- Release 1.5.1
* Mon Dec 14 2026 Elias Peraza <edp.matheus@gmail.com> - 1.5.0-1
- Release 1.5.0
* Tue Nov 17 2026 Elias Peraza <edp.matheus@gmail.com> - 1.4.3-1
- Release 1.4.3
* Mon Nov 16 2026 Elias Peraza <edp.matheus@gmail.com> - 1.4.2-1
- Release 1.4.2
* Sat Nov 14 2026 Elias Peraza <edp.matheus@gmail.com> - 1.4.1-1
- Release 1.4.1
* Sat Nov 14 2026 Elias Peraza <edp.matheus@gmail.com> - 1.3.0-1
- Release 1.3.0
* Sat Nov 07 2026 Elias Peraza <edp.matheus@gmail.com> - 1.2.1-1
- Release 1.2.1
* Fri Nov 06 2026 Elias Peraza <edp.matheus@gmail.com> - 1.2.0-1
- Release 1.2.0
* Fri Nov 06 2026 Elias Peraza <edpmath@users.noreply.github.com> - 1.0.0-1
- Initial release
