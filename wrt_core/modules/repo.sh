#!/usr/bin/env bash
# 上游源码拉取、清理和复位。

clone_repo() {
    if [[ ! -d $BUILD_DIR ]]; then
        echo "克隆仓库: $REPO_URL 分支: $REPO_BRANCH"
        if ! git_retry clone --depth 1 -b "$REPO_BRANCH" "$REPO_URL" "$BUILD_DIR"; then
            echo "错误：克隆仓库 $REPO_URL 失败" >&2
            exit 1
        fi
    fi
}


clean_up() {
    if [[ ! -d "$BUILD_DIR" ]]; then
        echo "Build directory $BUILD_DIR does not exist"
        return
    fi
    cd "$BUILD_DIR"
    if [[ -f ".config" ]]; then
        \rm -f ".config"
    fi
    if [[ -d "tmp" ]]; then
        \rm -rf "tmp"
    fi
    if [[ -d "logs" ]]; then
        \rm -rf "logs/*"
    fi
    if [[ -d "feeds" ]]; then
        ./scripts/feeds clean
    fi
    mkdir -p "tmp"
    echo "1" >"tmp/.build"
}


reset_feeds_conf() {
    # 所有源码修正都基于远端分支、发布标签或指定提交的干净状态。
    if git rev-parse --verify --quiet "refs/remotes/origin/$REPO_BRANCH" >/dev/null; then
        git_retry reset --hard "origin/$REPO_BRANCH"
        git_retry clean -f -d
        git_retry pull
    else
        # REPO_BRANCH 为标签（如 v24.10.7）：浅克隆后只有本地标签引用，无 origin/<标签> 与 pull 目标。
        if ! git rev-parse --verify --quiet "refs/tags/$REPO_BRANCH" >/dev/null; then
            git_retry fetch --depth 1 origin "refs/tags/$REPO_BRANCH:refs/tags/$REPO_BRANCH"
        fi
        git_retry reset --hard "refs/tags/$REPO_BRANCH"
        git_retry clean -f -d
    fi
    if [[ $COMMIT_HASH != "none" ]]; then
        git_retry checkout "$COMMIT_HASH"
    fi
}
