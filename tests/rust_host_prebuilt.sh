#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRIPT="$ROOT/wrt_core/ci/prepare_rust_host.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

make_fixture() {
    local build_root=$1
    local target=${2:-aarch64-unknown-linux-musl}
    local feed="$build_root/feeds/packages/lang/rust"
    local package="$build_root/package/emortal/quickfile/quickfile"

    mkdir -p "$feed" "$package" "$build_root/staging_dir/host/stamp"
    : >"$build_root/rules.mk"
    printf 'CONFIG_PACKAGE_quickfile=y\n' >"$build_root/.config"
    printf 'RUSTC_TARGET_ARCH:=%s\n' "$target" \
        >"$feed/rust-values.mk"
    cat >"$package/Makefile" <<'MAKE'
PKG_BUILD_DEPENDS:=rust/host

define Package/quickfile
  TITLE:=Quickfile fixture
endef
MAKE
    write_package_info "$build_root" quickfile
    cat >"$feed/Makefile" <<'MAKE'
PKG_VERSION:=1.94.1
PKG_SOURCE:=rustc-source.tar.xz
PKG_SOURCE_URL:=https://example.invalid/rust

define Host/Compile
	@touch "$(TOPDIR)/source-rust-build-ran"
endef

define HostBuild
.PHONY: host-compile
host-compile:
	$$(Host/Compile)
endef

$(eval $(call HostBuild))
MAKE
    cp "$feed/Makefile" "$feed/Makefile.original"
}

write_package_info() {
    local build_root=$1
    local package=$2
    local source=${3:-package/emortal/quickfile/Makefile}

    mkdir -p "$build_root/tmp"
    cat >"$build_root/tmp/.packageinfo" <<INFO
Source-Makefile: $source
Build-Depends: rust/host
Package: $package
INFO
}

make_fake_rustup() {
    local bin_dir=$1
    mkdir -p "$bin_dir"
    cat >"$bin_dir/rustup" <<'RUSTUP'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${RUSTUP_FAIL:-0}" == "1" ]]; then
    exit 1
fi

host="x86_64-unknown-linux-gnu"

case "${1:-}" in
    toolchain)
        version=${3:-}
        sysroot="${RUSTUP_HOME}/toolchains/${version}-${host}"
        mkdir -p "$sysroot/bin"
        for tool in cargo rustc rustdoc; do
            cat >"$sysroot/bin/$tool" <<TOOL
#!/usr/bin/env bash
printf '%s\\n' 'rustc 1.94.1 (fixture)'
TOOL
            chmod +x "$sysroot/bin/$tool"
        done
        ;;
    target)
        version=${4:-}
        target=${5:-}
        sysroot="${RUSTUP_HOME}/toolchains/${version}-${host}"
        mkdir -p "$sysroot/lib/rustlib/$target/lib"
        ;;
    run)
        version=${2:-}
        sysroot="${RUSTUP_HOME}/toolchains/${version}-${host}"
        if [[ "${3:-}" == "rustc" && "${4:-}" == "--print" && "${5:-}" == "sysroot" ]]; then
            printf '%s\n' "$sysroot"
        else
            "$sysroot/bin/${3:-rustc}" "${@:4}"
        fi
        ;;
    *)
        echo "unexpected rustup command: $*" >&2
        exit 2
        ;;
esac
RUSTUP
    chmod +x "$bin_dir/rustup"
}

BUILD="$WORK/build"
BIN="$WORK/bin"
make_fixture "$BUILD"
make_fake_rustup "$BIN"

mkdir -p "$BUILD/staging_dir/host/bin"
printf 'cached rustc\n' >"$BUILD/staging_dir/host/bin/rustc"
printf 'cached cargo\n' >"$BUILD/staging_dir/host/bin/cargo"
printf 'cached rustdoc\n' >"$BUILD/staging_dir/host/bin/rustdoc"
printf 'cached rust stamp\n' >"$BUILD/staging_dir/host/stamp/.rust_installed"

PATH="$BIN:/usr/bin:/bin" bash "$SCRIPT" prepare "$BUILD"
RUST_ROOT="$BUILD/staging_dir/host/rustup/toolchains/1.94.1-x86_64-unknown-linux-gnu"
[[ -L "$BUILD/staging_dir/host/bin/rustc" ]]
[[ $(readlink "$BUILD/staging_dir/host/bin/rustc") == "$RUST_ROOT/bin/rustc" ]]

make -C "$BUILD/feeds/packages/lang/rust" host-compile TOPDIR="$BUILD" \
    >"$WORK/host-compile.log"
if [[ -e "$BUILD/source-rust-build-ran" ]]; then
    echo "FAIL: host Rust source build ran instead of the prebuilt toolchain" >&2
    exit 1
fi
grep -Fq 'rustc 1.94.1 (fixture)' "$WORK/host-compile.log"

bash "$SCRIPT" cleanup "$BUILD"
cmp "$BUILD/feeds/packages/lang/rust/Makefile.original" \
    "$BUILD/feeds/packages/lang/rust/Makefile"
grep -Fq 'cached rustc' "$BUILD/staging_dir/host/bin/rustc"
[[ -f "$BUILD/staging_dir/host/stamp/.rust_installed" ]]
[[ -x "$RUST_ROOT/bin/rustc" ]]
echo "PASS: prebuilt host Rust bypasses source compile and restores shared cache state"

printf 'RUSTC_TARGET_ARCH:=x86_64-unknown-linux-musl\n' \
    >"$BUILD/feeds/packages/lang/rust/rust-values.mk"
PATH="$BIN:/usr/bin:/bin" bash "$SCRIPT" prepare "$BUILD"
OTHER_TARGET_ROOT="$BUILD/staging_dir/host/rustup/toolchains/1.94.1-x86_64-unknown-linux-gnu"
[[ -d "$OTHER_TARGET_ROOT/lib/rustlib/x86_64-unknown-linux-musl/lib" ]]
bash "$SCRIPT" cleanup "$BUILD"
grep -Fq 'cached rustc' "$BUILD/staging_dir/host/bin/rustc"
[[ ! -L "$BUILD/staging_dir/host/bin/rustc" ]]
echo "PASS: a second target reuses Rustup cache without leaving runner links in host staging"

TEMPLATE="$WORK/template"
make_fixture "$TEMPLATE"
TEMPLATE_PACKAGE="$TEMPLATE/package/emortal/quickfile/Makefile"
cat >"$TEMPLATE_PACKAGE" <<'MAKE'
PKG_NAME:=shadowsocks-rust
PKG_BUILD_DEPENDS:= \
	rust/host

define Package/$(PKG_NAME)/Default
  TITLE:=Template
endef

define Package/$(PKG_NAME)-sslocal
  TITLE:=Generated package
endef
MAKE
printf 'CONFIG_PACKAGE_shadowsocks-rust-sslocal=y\n' >"$TEMPLATE/.config"
write_package_info "$TEMPLATE" shadowsocks-rust-sslocal
PATH="$BIN:/usr/bin:/bin" bash "$SCRIPT" prepare "$TEMPLATE"
[[ -L "$TEMPLATE/staging_dir/host/bin/rustc" ]]
bash "$SCRIPT" cleanup "$TEMPLATE"
echo "PASS: evaluated package metadata detects a generated Rust package"

MULTILINE="$WORK/multiline"
make_fixture "$MULTILINE"
rm -f "$MULTILINE/tmp/.packageinfo"
MULTILINE_PACKAGE="$MULTILINE/package/emortal/quickfile/Makefile"
cat >"$MULTILINE_PACKAGE" <<'MAKE'
PKG_NAME:=shadowsocks-rust
PKG_BUILD_DEPENDS:= \
	rust/host

define Package/$(PKG_NAME)/Default
  TITLE:=Template
endef

define Package/$(PKG_NAME)-sslocal
  TITLE:=Generated package
endef
MAKE
printf 'CONFIG_PACKAGE_shadowsocks-rust-sslocal=y\n' >"$MULTILINE/.config"
PATH="$BIN:/usr/bin:/bin" bash "$SCRIPT" prepare "$MULTILINE"
[[ -L "$MULTILINE/staging_dir/host/bin/rustc" ]]
bash "$SCRIPT" cleanup "$MULTILINE"
echo "PASS: fallback dependency detection handles generated names and multiline Rust dependencies"

FALLBACK="$WORK/fallback"
make_fixture "$FALLBACK"
make_fake_rustup "$WORK/failing-bin"
if PATH="$WORK/failing-bin:/usr/bin:/bin" RUSTUP_FAIL=1 \
    bash "$SCRIPT" prepare "$FALLBACK" >"$WORK/fallback.log" 2>&1; then
    :
else
    echo "FAIL: unavailable runner toolchain aborted the source-build fallback" >&2
    exit 1
fi
cmp "$FALLBACK/feeds/packages/lang/rust/Makefile.original" \
    "$FALLBACK/feeds/packages/lang/rust/Makefile"
[[ ! -e "$FALLBACK/feeds/packages/lang/rust/ci-prebuilt.mk" ]]
grep -Fq "keeping the feed's source build" "$WORK/fallback.log"
echo "PASS: unavailable pinned toolchain leaves the source recipe untouched"

UNUSED="$WORK/unused"
make_fixture "$UNUSED"
: >"$UNUSED/.config"
STALE_ROOT="$UNUSED/staging_dir/host"
mkdir -p "$STALE_ROOT/bin" "$STALE_ROOT/stamp"
for tool in cargo rustc rustdoc; do
    ln -s "/old/runner/work/tree/staging_dir/host/rustup/toolchains/1.94.1-x86_64-unknown-linux-gnu/bin/$tool" \
        "$STALE_ROOT/bin/$tool"
done
touch "$STALE_ROOT/stamp/.rust_installed"
printf 'include ./ci-prebuilt.mk\n' >>"$UNUSED/feeds/packages/lang/rust/Makefile"
printf 'CI_RUST_ROOT:=/old/runner/work/tree/staging_dir/host/rustup/toolchains/stale\n' \
    >"$UNUSED/feeds/packages/lang/rust/ci-prebuilt.mk"
if PATH="$WORK/failing-bin:/usr/bin:/bin" RUSTUP_FAIL=1 \
    bash "$SCRIPT" prepare "$UNUSED" >"$WORK/unused.log" 2>&1; then
    :
else
    echo "FAIL: a build without Rust host dependencies did not skip setup" >&2
    exit 1
fi
grep -Fq 'no enabled package depends on rust/host' "$WORK/unused.log"
[[ ! -e "$UNUSED/feeds/packages/lang/rust/ci-prebuilt.mk" ]]
for tool in cargo rustc rustdoc; do
    [[ ! -e "$STALE_ROOT/bin/$tool" && ! -L "$STALE_ROOT/bin/$tool" ]]
done
[[ ! -e "$STALE_ROOT/stamp/.rust_installed" ]]
cmp "$UNUSED/feeds/packages/lang/rust/Makefile.original" \
    "$UNUSED/feeds/packages/lang/rust/Makefile"
echo "PASS: targets without Rust host dependencies avoid toolchain setup"

BAD_STATE="$WORK/bad-state"
OUTSIDE="$WORK/outside"
make_fixture "$BAD_STATE"
mkdir -p "$WORK/runner-temp/wrt-rust-prebuilt.anchor" "$OUTSIDE"
printf 'keep\n' >"$OUTSIDE/sentinel"
printf '%s\n' "$WORK/runner-temp/wrt-rust-prebuilt.anchor/../../outside" \
    >"$BAD_STATE/.wrt-rust-prebuilt-state"
if RUNNER_TEMP="$WORK/runner-temp" bash "$SCRIPT" cleanup "$BAD_STATE" \
    >"$WORK/bad-state.log" 2>&1; then
    echo "FAIL: cleanup accepted a traversal state path" >&2
    exit 1
fi
grep -Fq 'Invalid Rust cache state path' "$WORK/bad-state.log"
grep -Fq 'keep' "$OUTSIDE/sentinel"
echo "PASS: invalid state marker cannot direct cleanup outside runner temp"
