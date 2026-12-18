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
  `b516c96c4410dabd3949ed5bbc29535d61f94c0c`.
- `vikingyfy-owrt-mac80211.uc`:
  `package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc`,
  blob `f39d218a346ae22d86f52c7be4e1e0c77f1f14cb`.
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

## LuCI usteer status rendering

`usteer-render.inc` contains lines 454–490 of `applications/luci-app-usteer/htdocs/luci-static/resources/view/usteer/usteer.js`
from `immortalwrt/luci` (`openwrt-25.12`, commit `f3a8385c9ed93ded6a6ed61ee481a08d6864dc99`,
blob `92bde597c456b142dbc4f4b10e0bb3f7947c59df`, captured 2026-12-18).
Only the indentation on blank line 477 was removed. Run `bash tests/usteer.sh` with Node.js installed.
