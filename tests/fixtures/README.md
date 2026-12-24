# Feed QA snapshots

These files are immutable upstream inputs, not replacement implementations.

- `adguardhome.Makefile`: https://raw.githubusercontent.com/ZqinKing/luci-app-adguardhome/master/Makefile; Git blob `62b2c5ad74716d795df4cecf620201e99bcce62f`.
- `tcping.Makefile`: https://api.github.com/repos/Openwrt-Passwall/openwrt-passwall-packages/contents/tcping/Makefile?ref=main; Git blob `e4b867596b027a57a4ad492fcebe8daad0c85e9b`.
- `cups.Makefile`: https://api.github.com/repos/kenzok8/small-package/contents/cups/Makefile; Git blob `24df4ae4f89a97fe4666d385b6eca3de223c80dd`.
- `luci.mk`: immortalwrt/luci, Git blob `e95d73e38de1494017ed233cbf2b6ab18e211003`.

Captured on 2026-11-26. Upstream license and copyright headers are retained.
The CUPS fixture removes only the two spaces on blank line 110 to satisfy the repository whitespace check; all semantic lines are unchanged.

Run `bash tests/feed_sync.sh` for the offline root/sparse synchronization cases.
Run `bash tests/feed_index.sh /path/to/immortalwrt` with an upstream tree containing include, scripts, config, target, package, tools, toolchain and the root Makefiles. This runs real feed scanning and installation without compiling firmware.
The AdGuardHome, TCPing and CUPS Makefiles and LuCI rules are real inputs. Unchanged external catalogs use dependency doubles; their package implementations are outside this test.
`UPDATE_SCRIPT`, `CUSTOM_FEED_MODULE` and `FEED_SYNC_MODULE` support mutated copies without editing production files. `EVIDENCE_DIR` retains the generated index.

## VIKINGYFY ImmortalWrt Wi-Fi source fixtures

These fixtures are immutable upstream inputs for the VIKINGYFY `owrt` source
isolation and zero-fuzz patch tests.

- Source: `VIKINGYFY/immortalwrt` branch `owrt`, commit
  `734063f4543ac9dff62f2592839f16a2b060e65d`.
- `vikingyfy-owrt-mac80211.uc`:
  `package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc`,
  blob `d9d90fd4638eb1fe5cb9e8c82e24d90b2b284f52`.
- `vikingyfy-owrt-10-wifi-detect`:
  `package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect`,
  blob `1be470a438d365f3b5da51ba6d0769ea336f8641`.

The VIKINGYFY patch test copies these files unchanged before invoking the real
`fix_default_set()` branch and verifies the hotplug script remains byte-identical.

## OpenWrt PBR 1.2.4-2 fixtures

These fixtures are immutable upstream inputs for verifying `install_pbr_cmcc()`
against `pbr 1.2.4-2` (where the Netflix user include moved to `.uc`).

- Source: `openwrt/packages` branch `master`, commit
  `29ddb79f928677fe7f3b7ddd2a75b280b89ea334`, captured on 2026-12-09.
- `pbr-1.2.4.Makefile`: `net/pbr/Makefile`,
  blob `a9378c47ca031d0b6621c5b4d9d172069b7885fb`.
- `pbr-1.2.4.config`: `net/pbr/files/etc/config/pbr`,
  blob `2fae9ee166ed71e49550bf226bf17f2af5333435`.

## OpenAppFilter startup (#231)

`oaf-appfilter.init` comes from `destan19/OpenAppFilter` master, commit
`282ea051b10a4c0ffc67037d631793b655c50b9d`, `open-app-filter/files/appfilter.init`,
blob `e309e46b452b9a06c6c8607fb9c8d2828a441991` (2026-12-21).
Only trailing whitespace on a blank line was removed. Run `bash tests/oaf.sh`
to exercise the default configuration and service startup without a router.

## NetWiz automatic service wakeup (#235)

`huchd0/luci-app-netwiz` master at `e4fab9c191d8c554be87fd9539069cc075a05836`
(1.7.5, 2026-12-24), under `luci-app-netwiz/root/usr/libexec/rpcd/`:

- `netwiz`: lines 1–4 and 49–78, blob `054d81840ad8217b33456e8affe13194c886d212`.
- `netwiz_dev`: lines 1–4 and 23–44, blob `d44f6526abdb271b0cccd26b263581a6578feb54`.

These excerpts retain the complete wakeup functions, with whitespace on blank
lines removed. Run `bash tests/netwiz.sh` to exercise them against isolated services.
