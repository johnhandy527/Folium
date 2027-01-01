# Cytrus Pretendo Network patch

Optional core patch that teaches Cytrus' `soc:U` service about Pretendo Network, so hostnames that
games and the online system modules resolve themselves are redirected to Pretendo's servers as well.
This is the counterpart of Pretendo's SOC IPS patch, which redirects
`nncs1/nncs2.app.nintendowifi.net` to `*.app.pretendo.cc` on real hardware.

Folium already covers the `http:C` half of Pretendo support without any core change (see
[`PRETENDO.md`](../../PRETENDO.md)); this patch only adds the socket half.

Everything is header only, so the patch does not touch any build file: two new headers are added and
`System/core/hle/service/soc/soc_u.cpp` grows three lines.

## Applying

```sh
cd /path/to/Cytrus          # the submodule of this repository
git apply --check /path/to/Folium/Tools/cytrus-pretendo/pretendo.patch
git apply /path/to/Folium/Tools/cytrus-pretendo/pretendo.patch
```

The patch was generated against Cytrus `6f4205aff142bc73fab2abb4a65a9b83e1f4d1c8`; `git apply --3way`
if the submodule has moved on.

Reinstall/rebuild the Cytrus framework afterwards, otherwise Folium keeps using the old binary.

## What it does

* `System/include/cytrus/pretendo.h` — pure logic. Parses `pretendo-network.ini` and rewrites
  hostnames. No emulator dependencies, which is why it can be unit tested.
* `System/include/cytrus/pretendo_engine.h` — glue. Locates the configuration in the emulator's
  `sysdata` (and, failing that, the user directory), reloads it when the file changes, and logs what
  it rewrote.
* `System/core/hle/service/soc/soc_u.cpp` — `GetHostByName` and `GetAddrInfoImpl` resolve the
  redirected hostname instead of the requested one.

The configuration file is written by Folium whenever a Pretendo setting changes:

```ini
enabled=1
account_server=https://account.pretendo.cc/v1/api/
nasc_server=https://nasc.pretendo.cc/ac/
redirect=account.nintendo.net>account.pretendo.cc
suffix=nintendo.net>pretendo.cc
suffix=nintendowifi.net>pretendo.cc
suffix=pokemon-gl.com>pretendo.cc
```

* `redirect=` matches a whole hostname.
* `suffix=` matches a hostname and all of its subdomains, in the style of Pretendo's HTTP patch.
* The first matching rule wins, rules are matched case-insensitively, and unknown keys are ignored.
* When only `account_server`/`nasc_server` are set, the matching rules for
  `account.nintendo.net`/`nasc.nintendowifi.net` are derived from them.
* The file is re-read when it changes (throttled to once per second), so a settings change does not
  require restarting the emulator.

## Tests

```sh
cd Tools/cytrus-pretendo
make test      # builds and runs self_test against the pure header
```

The tests cover the configuration Folium actually writes, the disabled state, self-hosted deployments
(bare hosts, ports), rule precedence, suffix matching and URL host parsing.

## Limitations

* The patch does not build or run in this repository; there is no toolchain for the Cytrus core here.
  Only the pure logic is compiled and executed by `make test`.
* Rewriting the hostname does not rewrite the `Host:` header or the TLS SNI inside LLE'd SSL/HTTP
  system modules. If those modules are loaded from an unpatched NAND, requests may still fail
  validation; the supported route remains Pretendo's own patches applied inside the emulated NAND.
* Nothing here is endorsed by Pretendo Network. They support Azahar and Cemu.
