#!/bin/sh
# ============================================================
#  重新编译 probe.jar（应用名 / 图标 / 状态探测器）
#
#  用法：
#     sh tools/build-dex.sh /path/to/r8.jar /path/to/android.jar
#
#  r8.jar      : https://maven.google.com/web/index.html#com.android.tools:r8
#  android.jar : 任意一份 Android SDK platform 的 android.jar（API 21+ 即可）
#  需要 JDK 8 或更高版本（javac / jar 在 PATH 里）
#
#  注意：D8 自己要求 Java 11+ 运行。如果 PATH 里的 java 是 JDK 8，
#  会报 UnsupportedClassVersionError。做法是让 javac/jar 指向 JDK 8、
#  java 指向系统的 JDK 11+；设置了 JAVA_HOME 时会自动补 --lib rt.jar
#  消除 Comparator 反糖化警告。
# ============================================================

set -e

R8=${1:?"请传入 r8.jar 路径"}
AJAR=${2:?"请传入 android.jar 路径"}

LIBARG=""
if [ -n "$JAVA_HOME" ] && [ -f "$JAVA_HOME/jre/lib/rt.jar" ]; then
    LIBARG="--lib $JAVA_HOME/jre/lib/rt.jar"
fi

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"

rm -rf "$BUILD"
mkdir -p "$BUILD/classes" "$BUILD/dex"

echo "==> 编译 Java"
javac -encoding UTF-8 -source 1.8 -target 1.8 \
    -classpath "$AJAR" \
    -d "$BUILD/classes" \
    "$ROOT/src/shizukucompat/Probe.java"

echo "==> 转成 dex"
java -cp "$R8" com.android.tools.r8.D8 \
    --min-api 21 --release \
    --lib "$AJAR" $LIBARG \
    --output "$BUILD/dex" \
    "$BUILD"/classes/shizukucompat/*.class

echo "==> 打包 probe.jar"
cd "$BUILD/dex"
jar cf ../probe.jar classes.dex
cd "$ROOT"

cp "$BUILD/probe.jar" "$ROOT/bin/probe.jar"
echo "==> 完成：$ROOT/bin/probe.jar"
