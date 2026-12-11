#!/bin/bash
# 从官方源码重建键盘里的 Rime 引擎和词库（这些编译产物不进 Git 仓库）。
#   产物：Vendor/rime/{lib,include}  与  Keyboard/RimeShared/
#   用到：librime 1.18.0（BSD-3）+ librime-predict（BSD-3）+ 依赖库源码；
#         雾凇拼音 rime-ice（GPL-3.0，只装到你自己的手机，不随本仓库分发）；
#         librime-predict 官方联想数据 data-1.0（繁体，用 OpenCC 转成简体）。
#   需要：Xcode、Homebrew。第一次运行约 10 分钟。
# 用法：./scripts/setup-rime.sh          全部
#       ./scripts/setup-rime.sh data     只重建词库（引擎已编好时）
set -euo pipefail
export PATH=/opt/homebrew/bin:$PATH
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEPS="$ROOT/.deps"
P="$DEPS/ios-prefix"
LIBRIME_TAG=1.18.0
mkdir -p "$DEPS"
step() { echo; echo "=== $*"; }

brew list cmake >/dev/null 2>&1 || brew install cmake
brew list boost >/dev/null 2>&1 || brew install boost
for f in leveldb marisa yaml-cpp opencc; do brew list $f >/dev/null 2>&1 || brew install $f; done

# ---------- 源码 ----------
step "获取源码"
cd "$DEPS"
[ -d librime ] || git clone -q --depth 1 --branch $LIBRIME_TAG https://github.com/rime/librime.git
[ -d librime-predict ] || git clone -q --depth 1 https://github.com/rime/librime-predict.git
[ -d rime-ice ] || git clone -q --depth 1 https://github.com/iDvel/rime-ice.git
for r in rime-prelude rime-essay rime-pinyin-simp; do [ -d $r ] || git clone -q --depth 1 https://github.com/rime/$r.git; done
cd librime && git submodule update --init --depth 1 deps/leveldb deps/yaml-cpp deps/marisa-trie deps/opencc
rm -rf plugins/predict && cp -R ../librime-predict plugins/predict && rm -rf plugins/predict/.git

if [ "${1:-}" != "data" ]; then
IOS=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
     -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$P -DCMAKE_PREFIX_PATH=$P -DCMAKE_FIND_ROOT_PATH=$P
     -DBUILD_SHARED_LIBS=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON
     -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_POLICY_VERSION_MINIMUM=3.5)
SRC="$DEPS/librime/deps"
step "iOS 依赖：leveldb"
(cd $SRC/leveldb && cmake . -Bbuild-ios "${IOS[@]}" -DLEVELDB_BUILD_BENCHMARKS=OFF -DLEVELDB_BUILD_TESTS=OFF \
   -DLEVELDB_INSTALL=ON -DHAVE_CRC32C=0 -DHAVE_SNAPPY=0 -DHAVE_ZSTD=0 -DHAVE_TCMALLOC=0 >/dev/null && cmake --build build-ios --target install -j8 >/dev/null)
step "iOS 依赖：marisa"
(cd $SRC/marisa-trie && cmake . -Bbuild-ios "${IOS[@]}" -DBUILD_TESTING=OFF -DENABLE_TOOLS=OFF >/dev/null && cmake --build build-ios --target install -j8 >/dev/null)
step "iOS 依赖：yaml-cpp"
(cd $SRC/yaml-cpp && cmake . -Bbuild-ios "${IOS[@]}" -DYAML_CPP_BUILD_CONTRIB=OFF -DYAML_CPP_BUILD_TESTS=OFF -DYAML_CPP_BUILD_TOOLS=OFF >/dev/null && cmake --build build-ios --target install -j8 >/dev/null)
step "iOS 依赖：opencc（只编库）"
(cd $SRC/opencc && cmake . -Bbuild-ios "${IOS[@]}" -DOPENCC_ENABLE_INSTALL=OFF -DUSE_SYSTEM_MARISA=ON -DBUILD_OPENCC_JIEBA_PLUGIN=OFF \
   -DCMAKE_CXX_FLAGS="-I$P/include" >/dev/null && cmake --build build-ios --target libopencc -j8 >/dev/null \
   && mkdir -p $P/include/opencc && cp src/*.hpp src/opencc.h build-ios/src/Opencc_Export.h $P/include/opencc/ && cp build-ios/src/libopencc.a $P/lib/)
ln -sfn /opt/homebrew/include/boost $P/include/boost   # 只用 boost 头文件

step "iOS 版 librime（合并联想插件）"
cd "$DEPS/librime"
cmake . -Bbuild-ios "${IOS[@]}" -DBUILD_STATIC=ON -DBUILD_TEST=OFF -DBUILD_DATA=OFF -DBUILD_SAMPLE=OFF \
  -DENABLE_LOGGING=OFF -DBUILD_MERGED_PLUGINS=ON -DBUILD_TOOLS=OFF -DENABLE_EXTERNAL_PLUGINS=OFF -DENABLE_THREADING=OFF \
  -DCMAKE_CXX_FLAGS="-I$P/include -DBOOST_DLL_USE_STD_FS -DRIME_DLL=" >/dev/null   # 关闭日志时上游缺 RIME_DLL 宏
cmake --build build-ios -j8 2>&1 | grep -E "error:" || true
mkdir -p "$ROOT/Vendor/rime/lib" "$ROOT/Vendor/rime/include"
cp build-ios/lib/librime.a $P/lib/{libleveldb,libmarisa,libopencc,libyaml-cpp}.a "$ROOT/Vendor/rime/lib/"
cp src/rime_api*.h "$ROOT/Vendor/rime/include/"

step "macOS 版 librime（用来部署词库、生成联想数据库）"
cmake . -Bbuild-mac -DCMAKE_BUILD_TYPE=Release -DBUILD_TEST=OFF -DBUILD_DATA=OFF -DENABLE_LOGGING=OFF \
  -DBUILD_MERGED_PLUGINS=ON -DBUILD_TOOLS=ON -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_PREFIX_PATH=/opt/homebrew \
  -DCMAKE_CXX_FLAGS="-DRIME_DLL= -I/opt/homebrew/include" >/dev/null
cmake --build build-mac -j8 2>&1 | grep -E "error:" || true
fi

MACBIN="$DEPS/librime/build-mac"
export DYLD_LIBRARY_PATH="$MACBIN/lib"

step "联想数据库：官方数据转简体"
cd "$DEPS"
mkdir -p predict-data && cd predict-data
[ -f predict.txt ] || gh release download data-1.0 -R rime/librime-predict -p predict.txt 2>/dev/null \
  || curl -fsSL -o predict.txt https://github.com/rime/librime-predict/releases/download/data-1.0/predict.txt
opencc -c t2s.json -i predict.txt -o predict.s.txt
python3 - <<'PY'
from collections import defaultdict
d = defaultdict(lambda: defaultdict(float))
for line in open("predict.s.txt", encoding="utf-8"):
    p = line.rstrip("\n").split("\t")
    if len(p) != 3 or " " in p[0] or " " in p[1] or not p[0] or not p[1]:
        continue
    d[p[0]][p[1]] += float(p[2])
with open("predict.simp.txt", "w", encoding="utf-8") as f:
    for k in sorted(d):
        for t, w in sorted(d[k].items(), key=lambda x: -x[1])[:24]:
            f.write(f"{k}\t{t}\t{int(w)}\n")
PY
"$MACBIN/plugins/predict/bin/build_predict" predict.db < predict.simp.txt

step "部署雾凇拼音（去掉 Lua 组件，加联想）"
W="$DEPS/rime-data"
rm -rf "$W" && mkdir -p "$W/shared" "$W/user"
cd "$DEPS/rime-ice"
cp -R *.yaml cn_dicts en_dicts opencc custom_phrase.txt "$W/shared/"
rm -f "$W/shared"/double_pinyin*.yaml "$W/shared/t9.schema.yaml" "$W/shared/squirrel.yaml" "$W/shared/weasel.yaml" "$W/shared/recipe.yaml"
cp "$ROOT/rime/default.custom.yaml" "$ROOT/rime/rime_ice.custom.yaml" "$W/shared/"
cp "$DEPS/predict-data/predict.db" "$W/shared/"
# 小词库：Rime 官方简体拼音（rime-pinyin-simp + 八股文 essay + prelude 里雾凇没有的文件）
cp "$DEPS/rime-pinyin-simp/pinyin_simp."*.yaml "$DEPS/rime-essay/essay.txt" "$W/shared/"
for f in key_bindings.yaml punctuation.yaml symbols.yaml; do [ -f "$W/shared/$f" ] || cp "$DEPS/rime-prelude/$f" "$W/shared/"; done
cp "$ROOT/rime/pinyin_simp.custom.yaml" "$W/shared/"
# 雾凇的两个缩小版：精简（去掉腾讯词库）、基础（只留字表和基础词库）
(cd "$W/shared" && python3 - <<'PY2'
import re
src = open("rime_ice.schema.yaml", encoding="utf-8").read()
variants = {
    "rime_ice_lite": ("雾凇拼音·精简", ["cn_dicts/8105", "cn_dicts/base", "cn_dicts/ext", "cn_dicts/others"]),
    "rime_ice_base": ("雾凇拼音·基础", ["cn_dicts/8105", "cn_dicts/base", "cn_dicts/others"]),
}
for sid, (name, tables) in variants.items():
    s = src.replace("schema_id: rime_ice", "schema_id: " + sid).replace("dictionary: rime_ice", "dictionary: " + sid)
    s = re.sub(r"(\n  name: )[^\n]*", lambda m: m.group(1) + name, s, count=1)
    open(sid + ".schema.yaml", "w", encoding="utf-8").write(s)
    d = "---\nname: %s\nversion: \"1\"\nsort: by_weight\nimport_tables:\n%s...\n" % (sid, "".join("  - %s\n" % t for t in tables))
    open(sid + ".dict.yaml", "w", encoding="utf-8").write(d)
    open(sid + ".custom.yaml", "w", encoding="utf-8").write(open("rime_ice.custom.yaml", encoding="utf-8").read())
PY2
)
(cd "$W" && "$MACBIN/bin/rime_deployer" --build user shared shared/build >/dev/null)

step "复制到 Keyboard/RimeShared"
R="$ROOT/Keyboard/RimeShared"
rm -rf "$R" && mkdir -p "$R/build" "$R/en_dicts"
cp "$W/shared/build/"* "$R/build/"
cd "$W/shared"
cp default.yaml default.custom.yaml *.custom.yaml rime_ice*.schema.yaml pinyin_simp.schema.yaml melt_eng.schema.yaml radical_pinyin.schema.yaml \
   symbols_v.yaml symbols_caps_v.yaml predict.db custom_phrase.txt "$R/"
cp en_dicts/cn_en.txt "$R/en_dicts/"
cp -R opencc "$R/"
du -sh "$R"
echo; echo "完成。接着运行 ./build.sh install"
