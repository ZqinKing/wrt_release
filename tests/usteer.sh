#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BASE_PATH="$ROOT/wrt_core"
BUILD_DIR=$(mktemp -d)
trap 'rm -rf "$BUILD_DIR"' EXIT
echo "Usteer fixture: $BUILD_DIR"
source "${LUCI_FIXES_MODULE:-$BASE_PATH/modules/luci_fixes.sh}"

fix_usteer_nginx_ubus  # feed without the optional package
view="$BUILD_DIR/feeds/luci/applications/luci-app-usteer/htdocs/luci-static/resources/view/usteer/usteer.js"
mkdir -p "$(dirname "$view")"
cp "$ROOT/tests/fixtures/usteer-render.inc" "$view"
fix_usteer_nginx_ubus
cp "$view" "$BUILD_DIR/once"
fix_usteer_nginx_ubus
cmp "$BUILD_DIR/once" "$view"

# Run the patched render fragment with only the LuCI form surface it uses.
node - "$view" <<'JS'
const assert = require('node:assert/strict');
const fragment = require('node:fs').readFileSync(process.argv[2], 'utf8');
const render = new Function('data', 'form', '_', `
    'use strict';
    let Hosts, Remotehosts, Remoteinfo, Localinfo, Clients, WifiNetworks, Initscript;
    const Clientinfooverview = {}, HearingMap = {};
    function getCipherAKM() {}
    ${fragment}
    return m;
`);
class FormMap {
    constructor(name, title, warning) { this.warned = Boolean(warning); }
    options = [];
    section() { return this; }
    tab() {}
    taboption(tab) { this.options.push(tab); return {}; }
}
const translate = text => ({ format: value => text.replace('%s', value), toString: () => text });
for (const [list, running] of [
    [[{ local_info: {} }], true], [{ usteer: {} }, true],
    [[], false], [[{}], false], [{}, false], [null, false]
]) {
    const page = render([list], { Map: FormMap }, translate);
    assert.equal(page.warned, !running, JSON.stringify(list));
    assert.deepEqual(page.options, running ? ['status', 'hearingmap'] : [], JSON.stringify(list));
}
JS
echo 'PASS: usteer warning and status panels follow nginx and LuCI RPC results'
