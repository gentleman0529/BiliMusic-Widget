#!/bin/bash
# Sign an existing APK locally using the Android debug key of the original build machine.
set -eu
cd "$(dirname "$0")"
fail() { printf '错误：%s\n' "$1" >&2; exit 1; }
finish() {
  if [ -t 0 ] && [ "$(uname)" = Darwin ]; then
    read -r -p '按回车关闭窗口…' _unused || true
  fi
}
trap finish EXIT
apk=BiliMusic-Widget-1.12.1-arm64-v8a.apk
key="$HOME/.android/debug.keystore"
[ -s "$key" ] || fail '找不到这台电脑已有的 ~/.android/debug.keystore。请回到最初构建旧版的电脑，不要新建密钥。'
[ -f "$apk" ] && [ -f SHA256SUMS.txt ] || fail '请先完整解压下载包。'
expected=$(awk -v apk="$apk" '$2 == apk {print $1}' SHA256SUMS.txt)
if command -v sha256sum >/dev/null; then
  actual=$(sha256sum "$apk" | awk '{print $1}')
else
  actual=$(shasum -a 256 "$apk" | awk '{print $1}')
fi
[ -n "$expected" ] && [ "$expected" = "$actual" ] || fail '安装包校验失败，请重新下载。'
if [ -z "${JAVA_HOME:-}" ] && [ -d "/Applications/Android Studio.app/Contents/jbr/Contents/Home" ]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
if [ -n "${JAVA_HOME:-}" ]; then export PATH="$JAVA_HOME/bin:$PATH"; fi
signer=''
for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do
  [ -n "$sdk" ] || continue
  for tool in "$sdk"/build-tools/[0-9]*/apksigner; do
    [ ! -x "$tool" ] || signer=$tool
  done
  [ -z "$signer" ] || break
done
if [ -z "$signer" ]; then signer=$(command -v apksigner || true); fi
[ -x "$signer" ] || fail '找不到 Android SDK Build Tools 中的 apksigner。'
out="signed/${apk%.apk}-signed.apk"
[ ! -e "$out" ] || fail '输出文件已存在，请先另存已有的 signed 文件夹。'
mkdir -p signed
temp=$(mktemp -d ./signed/.tmp.XXXXXXXX)
cleanup() {
  rm -f "$temp/app.apk" "$temp/app.apk.idsig"
  rmdir "$temp" || true
  finish
}
trap cleanup EXIT
"$signer" sign --ks "$key" --ks-key-alias androiddebugkey --ks-pass pass:android --key-pass pass:android --out "$temp/app.apk" "$apk" || fail '本机的默认调试密钥无法签名。请检查旧版的签名方式。'
certificate() {
  local info
  info=$("$signer" verify --print-certs "$1") || return 1
  printf '%s\n' "$info" | awk '/Signer #1 certificate SHA-256 digest:/ {print $NF; exit}'
}
new=$(certificate "$temp/app.apk") || fail '签名校验失败。'
[ -n "$new" ] || fail '无法读取签名证书。'
if [ -f old.apk ]; then
  old=$(certificate old.apk) || fail '无法验证 old.apk 的签名。'
  [ "$old" = "$new" ] || fail '本机签名与旧版不同。请保留原应用，不要卸载。'
  echo '新旧签名证书一致。'
else
  echo '未提供 old.apk，无法预先确认旧版签名。如 Android 提示冲突，请保留原应用，不要卸载。'
fi
mv "$temp/app.apk" "$out"
printf '签名完成。请将此文件发到手机上安装：\n%s/%s\n' "$PWD" "$out"
