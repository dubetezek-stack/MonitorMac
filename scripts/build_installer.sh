#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.0.0}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MonitorMac"
BUILD_DIR="$ROOT/build/Release"
APP_PATH="$BUILD_DIR/${APP_NAME}.app"
DIST_DIR="$ROOT/dist"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/monitormac-pkg.XXXXXX")"

cleanup() {
  rm -rf "$WORK"
}
trap cleanup EXIT

zsh "$ROOT/scripts/baixa_motor.sh"

echo "==> [1/5] Compilando ${APP_NAME} ${VERSION} (Release)..."
xcodebuild \
  -project "$ROOT/${APP_NAME}.xcodeproj" \
  -scheme "$APP_NAME" \
  -configuration Release \
  CONFIGURATION_BUILD_DIR="$BUILD_DIR" \
  build

echo "==> Empacotando MonitorMacFanHelper.pkg (suporte a Touch ID no Instalador)..."
HELPER_BIN="$APP_PATH/Contents/Helpers/MonitorMacFanHelper"
HELPER_ROOT="$WORK/helper-root"
HELPER_SCRIPTS="$WORK/helper-scripts"
HELPER_RESOURCES="$WORK/helper-resources"
mkdir -p "$HELPER_ROOT/Library/PrivilegedHelperTools" "$HELPER_ROOT/Library/LaunchDaemons" "$HELPER_SCRIPTS" "$HELPER_RESOURCES"

cp -f "$HELPER_BIN" "$HELPER_ROOT/Library/PrivilegedHelperTools/com.monitormac.fanhelper"
chmod 755 "$HELPER_ROOT/Library/PrivilegedHelperTools/com.monitormac.fanhelper"

cat > "$HELPER_ROOT/Library/LaunchDaemons/com.monitormac.fanhelper.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.monitormac.fanhelper</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Library/PrivilegedHelperTools/com.monitormac.fanhelper</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
EOF
chmod 644 "$HELPER_ROOT/Library/LaunchDaemons/com.monitormac.fanhelper.plist"

cat > "$HELPER_SCRIPTS/postinstall" <<'EOF'
#!/usr/bin/env bash
/usr/bin/xattr -dr com.apple.quarantine /Library/PrivilegedHelperTools/com.monitormac.fanhelper 2>/dev/null || true
chown root:wheel /Library/PrivilegedHelperTools/com.monitormac.fanhelper /Library/LaunchDaemons/com.monitormac.fanhelper.plist
chmod 755 /Library/PrivilegedHelperTools/com.monitormac.fanhelper
chmod 644 /Library/LaunchDaemons/com.monitormac.fanhelper.plist
launchctl bootout system /Library/LaunchDaemons/com.monitormac.fanhelper.plist 2>/dev/null || true
sleep 0.5
launchctl enable system/com.monitormac.fanhelper 2>/dev/null || true
launchctl bootstrap system /Library/LaunchDaemons/com.monitormac.fanhelper.plist || true
launchctl kickstart -kp system/com.monitormac.fanhelper 2>/dev/null || true
exit 0
EOF
chmod +x "$HELPER_SCRIPTS/postinstall"

HELPER_COMPONENT_PKG="$WORK/helper-component.pkg"
pkgbuild \
  --root "$HELPER_ROOT" \
  --scripts "$HELPER_SCRIPTS" \
  --identifier "com.monitormac.fanhelper" \
  --version "$VERSION" \
  --ownership recommended \
  "$HELPER_COMPONENT_PKG"

cat > "$HELPER_RESOURCES/welcome.html" <<EOF
<!DOCTYPE html>
<html lang="pt-BR">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, sans-serif; color: #222; font-size: 13px; line-height: 1.5; }
h1 { font-size: 18px; margin-bottom: 8px; }
</style></head>
<body>
<h1>MonitorMac Fan Helper ${VERSION}</h1>
<p>Este instalador opcional autoriza o <strong>Controle Inteligente de Ventoinhas</strong> no AppleSMC.</p>
<p>Você pode confirmar com o <strong>Touch ID</strong> do Mac ou senha de administrador.</p>
<ul>
  <li>Watchdog de 15 segundos (retorna ao automático se o app fechar)</li>
  <li>Proteção térmica de segurança (força 100% acima do limite)</li>
</ul>
</body>
</html>
EOF

cat > "$HELPER_RESOURCES/conclusion.html" <<'EOF'
<!DOCTYPE html>
<html lang="pt-BR">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, sans-serif; color: #222; font-size: 13px; line-height: 1.5; }
h1 { font-size: 18px; margin-bottom: 8px; }
</style></head>
<body>
<h1>Helper autorizado!</h1>
<p>O <strong>MonitorMacFanHelper</strong> está ativo. Volte ao MonitorMac — o controle de ventoinhas será detectado automaticamente em instantes.</p>
</body>
</html>
EOF

cat > "$WORK/helper-distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>MonitorMac Fan Helper ${VERSION}</title>
    <welcome file="welcome.html" mime-type="text/html"/>
    <conclusion file="conclusion.html" mime-type="text/html"/>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <domains enable_localSystem="true"/>
    <choices-outline>
        <line choice="default">
            <line choice="com.monitormac.fanhelper"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="com.monitormac.fanhelper" visible="false">
        <pkg-ref id="com.monitormac.fanhelper"/>
    </choice>
    <pkg-ref id="com.monitormac.fanhelper" version="${VERSION}" onConclusion="none">helper-component.pkg</pkg-ref>
</installer-gui-script>
EOF

productbuild \
  --distribution "$WORK/helper-distribution.xml" \
  --package-path "$WORK" \
  --resources "$HELPER_RESOURCES" \
  "$WORK/MonitorMacFanHelper.pkg"

rm -f "$APP_PATH/Contents/Helpers/MonitorMacFanHelper.pkg"
mkdir -p "$APP_PATH/Contents/Resources"
cp -f "$WORK/MonitorMacFanHelper.pkg" "$APP_PATH/Contents/Resources/MonitorMacFanHelper.pkgdata"
# Re-sign only the outer app bundle (do NOT pass --deep, preserving widget entitlements)
codesign --force --sign - "$APP_PATH"

echo "==> [2/5] Verificando assinatura de código..."
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

mkdir -p "$DIST_DIR"
rm -f "$DIST_DIR/${APP_NAME}-${VERSION}.dmg" "$DIST_DIR/${APP_NAME}-${VERSION}.pkg"

echo "==> [3/5] Gerando instalador DMG..."
DMG_STAGE="$WORK/dmg-stage"
mkdir -p "$DMG_STAGE"
ditto "$APP_PATH" "$DMG_STAGE/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGE/Applications"

cat > "$DMG_STAGE/LEIA-ME.txt" <<'EOF'
MonitorMac — Instalacao
=======================

1. Arraste "MonitorMac.app" para a pasta "Applications" (Aplicativos).
2. Abra o MonitorMac pela pasta Aplicativos ou Spotlight.
3. Para adicionar o widget nativo do macOS:
   - Clique com o botao direito na Mesa -> "Editar Widgets..."
   - Pesquise por "MonitorMac" e arraste o tamanho desejado (Pequeno, Medio ou Grande).
4. Para o Widget Flutuante / Mesa estilo Apple:
   - Clique em "Widget Flutuante" no rodape da barra lateral do app.
   - Arraste para qualquer lugar da tela (a posicao e salva automaticamente).
   - Passe o mouse no canto superior direito para alternar entre "Na Mesa" e "Sempre no Topo (HUD)".
EOF

DMG_OUT="$DIST_DIR/${APP_NAME}-${VERSION}.dmg"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_OUT"

echo "==> Verificando DMG..."
hdiutil verify "$DMG_OUT"

echo "==> [4/5] Gerando instalador PKG..."
PKG_SCRIPTS="$WORK/pkg-scripts"
PKG_RESOURCES="$WORK/resources"
mkdir -p "$PKG_SCRIPTS" "$PKG_RESOURCES"

cat > "$PKG_SCRIPTS/preinstall" <<'EOF'
#!/usr/bin/env bash
# Encerra qualquer instancia antiga do MonitorMac (incluindo modo widget em segundo plano)
pkill -x MonitorMac 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -x MonitorMac >/dev/null 2>&1 || break
  sleep 0.2
done
pkill -9 -x MonitorMac 2>/dev/null || true
# Remove a instalacao antiga em /Applications para garantir substituicao limpa
rm -rf /Applications/MonitorMac.app
exit 0
EOF
chmod +x "$PKG_SCRIPTS/preinstall"

cat > "$PKG_SCRIPTS/postinstall" <<'EOF'
#!/usr/bin/env bash
if [ -d "/Applications/MonitorMac.app" ]; then
  CONSOLE_USER=$(/usr/bin/stat -f%Su /dev/console 2>/dev/null || true)
  if [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ] && [ "$CONSOLE_USER" != "loginwindow" ]; then
    /usr/sbin/chown -R "$CONSOLE_USER":admin /Applications/MonitorMac.app || true
  fi
  /usr/bin/xattr -dr com.apple.quarantine /Applications/MonitorMac.app 2>/dev/null || true
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted /Applications/MonitorMac.app || true
  if [ -f "/Library/PrivilegedHelperTools/com.monitormac.fanhelper" ] && [ -f "/Applications/MonitorMac.app/Contents/Helpers/MonitorMacFanHelper" ]; then
    cp -f "/Applications/MonitorMac.app/Contents/Helpers/MonitorMacFanHelper" "/Library/PrivilegedHelperTools/com.monitormac.fanhelper"
    /usr/bin/xattr -dr com.apple.quarantine "/Library/PrivilegedHelperTools/com.monitormac.fanhelper" 2>/dev/null || true
    chown root:wheel "/Library/PrivilegedHelperTools/com.monitormac.fanhelper"
    chmod 755 "/Library/PrivilegedHelperTools/com.monitormac.fanhelper"
    if [ -f "/Library/LaunchDaemons/com.monitormac.fanhelper.plist" ]; then
      launchctl bootout system /Library/LaunchDaemons/com.monitormac.fanhelper.plist 2>/dev/null || true
      sleep 0.5
      launchctl enable system/com.monitormac.fanhelper 2>/dev/null || true
      launchctl bootstrap system /Library/LaunchDaemons/com.monitormac.fanhelper.plist || true
      launchctl kickstart -kp system/com.monitormac.fanhelper 2>/dev/null || true
    fi
  fi
  if [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ] && [ "$CONSOLE_USER" != "loginwindow" ]; then
    CONSOLE_UID=$(/usr/bin/id -u "$CONSOLE_USER" 2>/dev/null || true)
    if [ -n "$CONSOLE_UID" ]; then
      /bin/launchctl asuser "$CONSOLE_UID" /usr/bin/open /Applications/MonitorMac.app 2>/dev/null || true
    fi
  fi
fi
exit 0
EOF
chmod +x "$PKG_SCRIPTS/postinstall"

PKG_ROOT="$WORK/pkg-root"
mkdir -p "$PKG_ROOT"
ditto "$APP_PATH" "$PKG_ROOT/${APP_NAME}.app"

COMPONENT_PLIST="$WORK/component.plist"
cat > "$COMPONENT_PLIST" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<array>
  <dict>
    <key>BundleHasStrictIdentifier</key>
    <true/>
    <key>BundleIsRelocatable</key>
    <false/>
    <key>BundleIsVersionChecked</key>
    <false/>
    <key>BundleOverwriteAction</key>
    <string>upgrade</string>
    <key>RootRelativeBundlePath</key>
    <string>MonitorMac.app</string>
  </dict>
</array>
</plist>
EOF

COMPONENT_PKG="$WORK/${APP_NAME}-component.pkg"
pkgbuild \
  --root "$PKG_ROOT" \
  --component-plist "$COMPONENT_PLIST" \
  --install-location "/Applications" \
  --scripts "$PKG_SCRIPTS" \
  --identifier "com.monitormac.app" \
  --version "$VERSION" \
  "$COMPONENT_PKG"

cat > "$PKG_RESOURCES/welcome.html" <<EOF
<!DOCTYPE html>
<html lang="pt-BR">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, sans-serif; color: #222; font-size: 13px; line-height: 1.5; }
h1 { font-size: 18px; margin-bottom: 8px; }
</style></head>
<body>
<h1>Bem-vindo ao MonitorMac ${VERSION}</h1>
<p>Este instalador encerrará qualquer versão antiga aberta, substituirá completamente o app em <strong>/Applications/MonitorMac.app</strong> e registrará automaticamente o widget nativo do macOS.</p>
<p>Recursos incluídos:</p>
<ul>
  <li>Monitoramento de CPU por núcleo (Super e Performance)</li>
  <li>GPU por motores (Device, Renderer, Tiler) e memória unificada</li>
  <li>Temperaturas e ventoinhas em tempo real via AppleSMC</li>
  <li>Barra de Menu, Widget estilo Apple na Mesa e WidgetKit nativo</li>
</ul>
</body>
</html>
EOF

cat > "$PKG_RESOURCES/conclusion.html" <<'EOF'
<!DOCTYPE html>
<html lang="pt-BR">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, sans-serif; color: #222; font-size: 13px; line-height: 1.5; }
h1 { font-size: 18px; margin-bottom: 8px; }
</style></head>
<body>
<h1>Instalação concluída!</h1>
<p>A versão anterior foi substituída e o novo <strong>MonitorMac</strong> foi instalado em <strong>/Applications/MonitorMac.app</strong> e será aberto automaticamente.</p>
<p>Para usar o widget nativo, clique com o botão direito na Mesa → <em>Editar Widgets…</em> → pesquise por <strong>MonitorMac</strong>.</p>
</body>
</html>
EOF

cat > "$WORK/distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>${APP_NAME} ${VERSION}</title>
    <welcome file="welcome.html" mime-type="text/html"/>
    <conclusion file="conclusion.html" mime-type="text/html"/>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <domains enable_localSystem="true"/>
    <choices-outline>
        <line choice="default">
            <line choice="com.monitormac.app"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="com.monitormac.app" visible="false">
        <pkg-ref id="com.monitormac.app"/>
    </choice>
    <pkg-ref id="com.monitormac.app" version="${VERSION}" onConclusion="none">${APP_NAME}-component.pkg</pkg-ref>
</installer-gui-script>
EOF

PKG_OUT="$DIST_DIR/${APP_NAME}-${VERSION}.pkg"
productbuild \
  --distribution "$WORK/distribution.xml" \
  --package-path "$WORK" \
  --resources "$PKG_RESOURCES" \
  "$PKG_OUT"

echo "==> [5/5] Verificando pacote PKG..."
xar -tf "$PKG_OUT"

echo ""
echo "Instaladores gerados com sucesso:"
ls -lh "$DMG_OUT" "$PKG_OUT"
